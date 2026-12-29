import AppKit
import ItamaeCore
import Testing
import UserNotifications
@testable import Itamae

private let start = Date(timeIntervalSince1970: 1_800_000_000)

private func id(_ n: Int) -> ThreadID { ThreadID(board: "soft", key: "\(1_700_000_000 + n)")! }

private func record(count: Int = 1, mine: Set<Int>? = [1], postedAt: Date? = start, readUpTo: Int = 0) -> ThreadRecord {
    ThreadRecord(title: "題", host: host, lastModified: nil, count: count, readUpTo: readUpTo, openedAt: start,
                 mine: mine, postedAt: postedAt)
}

/// `>>1` への返信が `replies` 件ある dat
private func replied(_ replies: Int) -> String { dat(1 + replies) { $0 == 1 ? "自分" : "&gt;&gt;1 返信\($0)" } }

@MainActor private final class Watch {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let transport = DatTransport()
    let preferences: Preferences
    var now = start
    private(set) var model: AppModel!
    private(set) var watch: ReplyWatch!
    var sent: [UNNotificationRequest] = []
    var authorized = 0
    var isFrontmost = false
    var slept: [TimeInterval] = []

    init(_ records: [ThreadID: ThreadRecord], setUp: (Preferences) -> Void = { _ in }) throws {
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        setUp(preferences)
        try StateStore(directory: folder).save(AppState(threads: Dictionary(uniqueKeysWithValues: records.map {
            ($0.key.storageKey, $0.value)
        })))
        model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                         now: { [weak self] in self?.now ?? start })
        watch = ReplyWatch(model: model, preferences: preferences, now: { [weak self] in self?.now ?? start })
        // 時計はテストが進める。予定は待ったままにして、`step` で1回ずつ動かす
        watch.sleep = { [weak self] in
            self?.slept.append(Double($0.components.seconds))
            try? await Task.sleep(for: .seconds(3600))
        }
        watch.send = { [weak self] in self?.sent.append($0) }
        watch.authorize = { [weak self] in self?.authorized += 1 }
        watch.isFrontmost = { [weak self] in self?.isFrontmost ?? false }
    }

    var bodies: [String] { sent.map(\.content.body) }

    func clean() {
        watch.stop()
        model.flush()
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor struct ReplyWatchTests {
    @Test func 調べるのは三日以内で生きているスレを新しい順に十個まで() throws {
        var records = Dictionary(uniqueKeysWithValues: (1...3).map { (id($0), record(postedAt: start - Double($0))) })
        records[id(20)] = record(postedAt: start - 3 * 86400 - 1)
        records[id(21)] = record(count: 1000)
        records[id(22)] = record(mine: nil)
        records[id(23)] = record(postedAt: nil)
        let w = try Watch(records); defer { w.clean() }
        #expect(w.model.replyTargets().map(\.id) == (1...3).map { id($0) })

        let many = try Watch(Dictionary(uniqueKeysWithValues: (1...12).map { (id($0), record(postedAt: start - Double($0))) }))
        defer { many.clean() }
        #expect(many.model.replyTargets().map(\.id) == (1...10).map { id($0) })
    }

    @Test func 新しい返信は一度だけ知らせ四件以上はまとめる() async throws {
        let w = try Watch([id(1): record()]); defer { w.clean() }
        await w.transport.set(datURL(id(1)), replied(2))
        await w.watch.check()
        #expect(w.bodies == ["2: >>1 返信2", "3: >>1 返信3"])
        #expect(w.sent.map(\.content.title) == ["題", "題"])
        #expect(w.sent[0].content.userInfo["number"] as? Int == 2)
        w.now += 400
        await w.watch.check()
        #expect(w.sent.count == 2)
        await w.transport.set(datURL(id(1)), replied(6))
        w.now += 400
        await w.watch.check()
        #expect(w.bodies.last == "返信が 4 件あります" && w.sent.count == 3)
        #expect(w.sent[2].content.userInfo["number"] as? Int == 4)
    }

    @Test func NGの番号と前面で開いているスレは知らせない() async throws {
        let w = try Watch([id(1): record()]); defer { w.clean() }
        await w.model.addNG(NGEntry(.word, "返信2")) { _ in true }
        await w.transport.set(datURL(id(1)), replied(2))
        await w.watch.check()
        #expect(w.bodies == ["3: >>1 返信3"])

        w.isFrontmost = true
        await w.transport.set(datURL(id(1)), replied(3))
        w.now += 400
        await w.model.open(id(1), host: host)
        #expect(w.sent.count == 1)
        w.isFrontmost = false
        await w.transport.set(datURL(id(1)), replied(4))
        w.now += 400
        await w.model.refresh()
        #expect(w.bodies.last == "5: >>1 返信5")
    }

    @Test func 時計が戻っても間隔より長く待たずまた調べる() async throws {
        let w = try Watch([id(1): record()]); defer { w.clean() }
        await w.transport.set(datURL(id(1)), replied(0))
        await w.watch.check()
        w.now -= 3600
        w.watch.schedule()
        for _ in 0..<100 { await Task.yield() }
        #expect(w.slept.last == 300)
        w.now += 300
        await w.watch.check()
        // スレの間隔も戻った時計から数え直すので、10秒後に取れる
        w.now += 10
        await w.watch.check()
        #expect(await w.transport.requests.count == 2)
    }

    @Test func オフなら取りに行かない() async throws {
        let w = try Watch([id(1): record()]) { $0.notifiesReplies = false }
        defer { w.clean() }
        w.watch.schedule()
        await w.watch.check()
        #expect(w.watch.timer == nil)
        #expect(await w.transport.requests.isEmpty)
    }

    @Test func 一つずつ間をあけて取り失敗したら間隔を延ばす() async throws {
        let w = try Watch([id(1): record(postedAt: start), id(2): record(postedAt: start - 1)]); defer { w.clean() }
        func wait() async throws -> TimeInterval {
            w.slept = []
            w.watch.schedule()
            while w.slept.isEmpty { await Task.yield() }
            return w.slept.last!
        }
        #expect(try await wait() == 0)
        await w.watch.check()
        // 1つ目は失敗した。2つ目は、続けて取らずに少しあける
        #expect(try await wait() == 10)
        w.now += 10
        await w.transport.set(datURL(id(2)), replied(0))
        await w.watch.check()
        #expect(await w.transport.requests == [datURL(id(1)), datURL(id(2))])
        // 成功は 5 分、失敗は 10 分あける
        #expect(try await wait() == 300)
        w.now += 300
        await w.watch.check()
        #expect(await w.transport.requests.last == datURL(id(2)))
        w.now += 290
        #expect(try await wait() == 0)
    }

    @Test func 書き込みに成功すると許可を求め通知の対象になる() async throws {
        let w = try Watch([id(1): record(mine: nil, postedAt: nil)]); defer { w.clean() }
        await w.transport.set(datURL(id(1)), dat(1))
        await w.model.open(id(1), host: host)
        #expect(w.authorized == 0)
        w.model.sleep = { [weak w] _ in w?.now += 11 }
        await w.transport.answerPost(resnum: 2) {}
        w.model.setDraft(Draft(name: "", mail: "", message: "本文"), for: id(1))
        await w.model.submitDraft()
        #expect(w.authorized == 1)
        await w.model.open(id(2), host: host)
        #expect(w.model.replyTargets().map(\.id) == [id(1)])
    }

    @Test func 開いているスレも五分たてば自動更新と同じように調べる() async throws {
        let w = try Watch([id(1): record()]) { $0.autoRefresh = true }
        defer { w.clean() }
        // ウインドウをしまっていて、自動更新は動いていない
        let auto = AutoRefresh(model: w.model, preferences: w.preferences, now: { [weak w] in w?.now ?? start })
        auto.isWindowVisible = { false }
        await w.transport.set(datURL(id(1)), replied(0))
        await w.model.open(id(1), host: host)
        await w.transport.set(datURL(id(1)), replied(1))
        await w.watch.check()
        #expect(w.sent.isEmpty)
        w.now += 300
        await w.watch.check()
        #expect(w.bodies == ["2: >>1 返信2"])
        #expect(w.model.thread?.posts.count == 2 && w.model.thread?.isAutoUpdate == true)
        await w.transport.remove(datURL(id(1)))
        for _ in 1...3 {
            w.now += 3600
            await w.watch.check()
        }
        #expect(await w.transport.requests.count == 5)
        #expect(w.model.notice == nil)
    }

    @Test func 時刻が来る前に起きたら予定を作り直す() async throws {
        let w = try Watch([id(1): record()]); defer { w.clean() }
        await w.transport.set(datURL(id(1)), replied(0))
        await w.watch.check()
        while w.slept.isEmpty { await Task.yield() }
        // 時計が少し戻ると、起きた時点でまだ時刻になっていない
        w.now += 299.5
        w.watch.stop()
        w.slept = []
        await w.watch.check()
        for _ in 0..<1000 where w.slept.isEmpty { await Task.yield() }
        // すぐには繰り返さない
        #expect(w.watch.timer != nil && w.slept.last == 1)
    }

    @Test func 通知を押すとスレと番号を渡す() async throws {
        let w = try Watch([id(1): record()]); defer { w.clean() }
        var opened: [String] = []
        w.watch.open = { opened.append("\($0.key) \($1) \($2)") }
        await w.transport.set(datURL(id(1)), replied(1))
        await w.watch.check()
        let target = try #require(ReplyWatch.Target(w.sent[0].content.userInfo))
        await w.watch.open(target.id, target.host, target.number)
        #expect(opened == ["1700000001 egg.5ch.io 2"])
        #expect(ReplyWatch.Target(["board": "../x", "key": "1700000001", "host": "egg.5ch.io", "number": 1]) == nil)
    }
}

@MainActor struct JumpTests {
    @Test func 通知のレスはスレを開いた後に見える() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(100))
        s.controller.jump(to: 60, in: viewA)
        try await s.open(viewA, count: 100)
        try await s.wait { s.controller.selectedPost == 60 && s.y > 0 }
    }
}
