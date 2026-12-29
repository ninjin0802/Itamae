import Foundation
import ItamaeCore
import Observation

/// 今開いているスレか、今選んでいる板の一覧（`list`）を、間をあけて取り直す。待っている予定は1つだけで、見回りはしない
@MainActor final class AutoRefresh {
    private let model: AppModel
    private let preferences: Preferences
    private let now: () -> Date
    private let isList: Bool
    var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    var isWindowVisible: () -> Bool = { true }
    var screensAsleep = false { didSet { schedule() } }
    private(set) var timer: Task<Void, Never>?
    private var id: String?
    /// 取り直す相手。スレか板の名前
    private var target: String? {
        guard isList else { return model.thread?.id.storageKey }
        return if case .board(let board) = model.selection { board.directory } else { nil }
    }
    /// 間隔を延ばす段と、続けて失敗した回数
    private var step = 0, failures = 0
    /// 直前の取得が失敗した
    private var failed = false
    private var last: Date

    init(model: AppModel, preferences: Preferences, now: @escaping () -> Date, list: Bool = false) {
        self.model = model
        self.preferences = preferences
        self.now = now
        isList = list
        last = now()
        let fetched: (Bool, (any Error)?, Bool) -> Void = { [weak self] added, error, isAuto in
            self?.fetched(added: added, error: error, isAuto: isAuto)
        }
        if list { model.didFetchList = fetched } else { model.didFetch = fetched }
        Task { [weak self, model, preferences] in
            for await _ in Observations({
                if list { return "\(preferences.autoRefresh) \(model.selection?.hashValue ?? 0)" }
                return "\(preferences.autoRefresh) \(preferences.refreshInterval) \(model.thread?.id.storageKey ?? "") \(model.thread?.isGone ?? false)"
                    + " \(model.thread?.posts.count ?? 0)"
            }) {
                guard let self else { return }
                schedule()
            }
        }
    }

    /// 条件が変わるたびに呼び、次の予定を作り直す
    func schedule() {
        follow()
        timer?.cancel()
        timer = nil
        guard preferences.autoRefresh, target != nil, isList || model.thread.map({ !$0.isGone && $0.posts.count < 1000 }) == true,
              failures < 3, !screensAsleep, isWindowVisible()
        else { return }
        // 時計が戻されても、間隔より長く待たない
        last = min(last, now())
        // 一覧は 15 秒から、失敗の後のスレは 30 秒から、ほかは設定の秒数から倍にする
        let backoff = Double(1 << min(step, 2))
        let interval = isList ? 15 * backoff : failed ? 30 * backoff
            : min(preferences.refreshInterval * Double(1 << min(step, 6)), 60)
        let wait = max(0, last.addingTimeInterval(interval).timeIntervalSince(now()))
        timer = Task { [weak self, sleep] in
            await sleep(.seconds(wait))
            guard !Task.isCancelled, let self else { return }
            // ここから先は取り消さない。取り消すと通信まで切れて失敗に数えてしまう
            timer = nil
            // 失敗の間隔が残っていて取れないときと、返信の確認が同じスレを取得中で結果が届かないときは、数え直して待つ
            let wait = isList ? await model.autoRefreshList() : await model.autoRefresh()
            if wait > 0 || timer == nil {
                last = now()
                schedule()
            }
        }
    }

    private func follow() {
        guard target != id else { return }
        id = target
        step = 0
        failures = 0
        failed = false
        last = now()
    }

    private func fetched(added: Bool, error: (any Error)?, isAuto: Bool) {
        follow()
        last = now()
        failed = error != nil
        if let error {
            step += 1
            // オフの間の失敗は数えない。オンにしたときに、黙って止まったままにしないため
            failures = preferences.autoRefresh ? failures + 1 : 0
            if failures == 3 { model.autoRefreshStopped(error, list: isList) }
        } else {
            failures = 0
            step = added || !isAuto ? 0 : step + 1
        }
        schedule()
    }
}
