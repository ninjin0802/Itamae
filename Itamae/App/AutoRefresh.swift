import Foundation
import ItamaeCore
import Observation

/// 今開いているスレだけを、間をあけて取り直す。待っている予定は1つだけで、見回りはしない
@MainActor final class AutoRefresh {
    private let model: AppModel
    private let preferences: Preferences
    private let now: () -> Date
    var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    var isWindowVisible: () -> Bool = { true }
    var screensAsleep = false { didSet { schedule() } }
    private(set) var timer: Task<Void, Never>?
    private var id: ThreadID?
    /// 間隔を延ばす段と、続けて失敗した回数
    private var step = 0, failures = 0
    private var last: Date

    init(model: AppModel, preferences: Preferences, now: @escaping () -> Date) {
        self.model = model
        self.preferences = preferences
        self.now = now
        last = now()
        model.didFetch = { [weak self] added, error, isAuto in self?.fetched(added: added, error: error, isAuto: isAuto) }
        Task { [weak self, model, preferences] in
            for await _ in Observations({
                "\(preferences.autoRefresh) \(model.thread?.id.storageKey ?? "") \(model.thread?.isGone ?? false)"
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
        guard preferences.autoRefresh, let thread = model.thread, !thread.isGone, thread.posts.count < 1000,
              failures < 3, !screensAsleep, isWindowVisible()
        else { return }
        // 時計が戻されても、間隔より長く待たない
        last = min(last, now())
        let interval = 30 * Double(1 << min(step, 2))
        let wait = max(0, last.addingTimeInterval(interval).timeIntervalSince(now()))
        timer = Task { [weak self, sleep] in
            await sleep(.seconds(wait))
            guard !Task.isCancelled, let self else { return }
            // ここから先は取り消さない。取り消すと通信まで切れて失敗に数えてしまう
            timer = nil
            // 失敗の間隔が残っていて取れないときと、返信の確認が同じスレを取得中で結果が届かないときは、数え直して待つ
            if await model.autoRefresh() > 0 || timer == nil {
                last = now()
                schedule()
            }
        }
    }

    private func follow() {
        guard model.thread?.id != id else { return }
        id = model.thread?.id
        step = 0
        failures = 0
        last = now()
    }

    private func fetched(added: Bool, error: (any Error)?, isAuto: Bool) {
        follow()
        last = now()
        if let error {
            step += 1
            // オフの間の失敗は数えない。オンにしたときに、黙って止まったままにしないため
            failures = preferences.autoRefresh ? failures + 1 : 0
            if failures == 3 { model.autoRefreshStopped(error) }
        } else {
            failures = 0
            step = added || !isAuto ? 0 : step + 1
        }
        schedule()
    }
}
