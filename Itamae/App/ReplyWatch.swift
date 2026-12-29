import AppKit
import ItamaeCore
import Observation
import UserNotifications

/// 自分への返信を調べて知らせる。待っている予定は1つだけで、一度に1つのスレを取る
@MainActor final class ReplyWatch: NSObject {
    /// 通知を押したときの行き先
    struct Target: Sendable {
        let id: ThreadID
        let host: String
        let number: Int

        init?(_ info: [AnyHashable: Any]) {
            guard let board = info["board"] as? String, let key = info["key"] as? String,
                  let id = ThreadID(board: board, key: key), let host = info["host"] as? String,
                  let number = info["number"] as? Int
            else { return nil }
            self.id = id
            self.host = host
            self.number = number
        }
    }

    private let model: AppModel
    private let preferences: Preferences
    private let now: () -> Date
    var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    // 通知の仕組みは AppDelegate がつなぐ。テストでは本物の許可を求めない
    var send: (UNNotificationRequest) -> Void = { _ in }
    var authorize: () -> Void = {}
    var isFrontmost: () -> Bool = { NSApp.isActive }
    var open: (ThreadID, _ host: String, _ number: Int) async -> Void = { _, _, _ in }

    private(set) var timer: Task<Void, Never>?
    private var failures: [ThreadID: Int] = [:]
    private var checked: Date?
    private var isChecking = false

    init(model: AppModel, preferences: Preferences, now: @escaping () -> Date) {
        self.model = model
        self.preferences = preferences
        self.now = now
        super.init()
        model.didPost = { [weak self] in
            guard let self, self.preferences.notifiesReplies else { return }
            authorize()
        }
        model.didReceiveReplies = { [weak self] in self?.notify($0, host: $1, title: $2, $3) }
        Task { [weak self, model, preferences] in
            for await _ in Observations({
                "\(preferences.notifiesReplies) " + model.replyTargets().map(\.id.storageKey).joined(separator: " ")
            }) {
                guard let self else { return }
                schedule()
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// 次に調べるスレと、その時刻
    private func next() -> (id: ThreadID, host: String, due: Date)? {
        guard preferences.notifiesReplies else { return nil }
        return model.replyTargets().map { target in
            let interval = min(300 * pow(2, Double(failures[target.id] ?? 0)), 3600)
            let due = model.lastFetch(target.id)?.addingTimeInterval(interval) ?? .distantPast
            return (target.id, target.host, due)
        }.min { $0.due < $1.due }
    }

    func schedule() {
        stop()
        guard !isChecking, let next = next() else { return }
        // 時計が戻されたら今から数え直す
        checked = checked.map { min($0, now()) }
        // 起動直後などに、たくさんのスレを続けて取らない
        let due = max(next.due, checked?.addingTimeInterval(10) ?? .distantPast)
        // 起きた時点で時刻の手前だと作り直すので、1秒より短くは待たない
        let remaining = due.timeIntervalSince(now())
        let wait = remaining > 0 ? max(1, remaining) : 0
        timer = Task { [weak self, sleep] in
            await sleep(.seconds(wait))
            guard !Task.isCancelled, let self else { return }
            // ここから先は取り消さない。取り消すと通信まで切れて失敗に数えてしまう
            timer = nil
            await check()
        }
    }

    /// 時刻が来ているスレを1つだけ調べる
    func check() async {
        guard !isChecking, let next = next() else { return }
        // 時計が戻るか、待つ間に開いているスレが取り直されると、まだ時刻でないことがある
        guard next.due <= now() else { return schedule() }
        isChecking = true
        let succeeded = await model.checkReplies(next.id, host: next.host)
        failures[next.id] = succeeded ? nil : (failures[next.id] ?? 0) + 1
        checked = now()
        isChecking = false
        schedule()
    }

    private func notify(_ id: ThreadID, host: String, title: String, _ replies: [Post]) {
        let hidden = NG.matches(replies, model.ngEntries)
        let replies = replies.filter { hidden[$0.number] == nil }
        guard preferences.notifiesReplies, let first = replies.first, !(model.thread?.id == id && isFrontmost())
        else { return }
        func request(_ number: Int, _ body: String) -> UNNotificationRequest {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.userInfo = ["board": id.board, "key": id.key, "host": host, "number": number]
            return UNNotificationRequest(identifier: "reply/\(id.storageKey)/\(number)", content: content, trigger: nil)
        }
        if replies.count >= 4 {
            send(request(first.number, "返信が \(replies.count) 件あります"))
        } else {
            for post in replies {
                send(request(post.number, "\(post.number): " + PostBody.plainText(post.rawBody).prefix(100)))
            }
        }
    }
}

extension ReplyWatch: UNUserNotificationCenterDelegate {
    // アプリが前面でも、ほかのスレへの返信は出す
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard let target = Target(response.notification.request.content.userInfo) else { return }
        await open(target)
    }

    private func open(_ target: Target) async {
        await open(target.id, target.host, target.number)
    }
}
