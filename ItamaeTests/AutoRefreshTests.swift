import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 待ちを手で進める自動更新
@MainActor private final class Timed {
    let s: Screen
    let list: Bool
    let auto: AutoRefresh
    var visible = true
    /// 頼まれた待ちの秒数
    private(set) var waits: [Double] = []
    private var sleepers: [CheckedContinuation<Void, Never>?] = []

    init(on: Bool = true, list: Bool = false, screen: Screen? = nil) {
        s = screen ?? Screen()
        self.list = list
        s.preferences.autoRefresh = on
        weak var this: Timed?
        auto = AutoRefresh(model: s.model, preferences: s.preferences, now: { this?.s.now ?? Date() }, list: list)
        this = self
        auto.isWindowVisible = { this?.visible ?? false }
        auto.sleep = { duration in
            await withCheckedContinuation { continuation in
                guard let this else { return continuation.resume() }
                this.waits.append(Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
                this.sleepers.append(continuation)
            }
        }
    }

    var isIdle: Bool { auto.timer == nil }
    var requests: Int { get async { await s.transport.requests.count } }

    func open(_ count: Int = 3, _ id: ThreadID = viewA) async throws {
        await s.transport.set(datURL(id), dat(count))
        let before = waits.count
        await s.model.open(id, host: host)
        try await s.wait { self.waits.count > before }
        await settle()
    }

    /// 板を選んで、一覧の予定が待ちに入るまで待つ
    func select(_ board: Board = soft, _ body: String = subjects(3)) async throws {
        await s.transport.set(listURL(board), body)
        let before = waits.count
        await s.model.select(.board(board))
        try await s.wait { self.waits.count > before }
        await settle()
    }

    /// 取り消された予定の後ろにある、今の予定が待ちに入るまで譲る
    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private func resume(_ n: Int) {
        sleepers[n]?.resume()
        sleepers[n] = nil
    }

    /// 今の予定を実行して、取得が終わるまで待つ
    func fire() async throws {
        await settle()
        let count = waits.count, before = await requests
        s.now += waits[count - 1]
        resume(count - 1)
        for _ in 0..<500 {
            // 自動の取得は読み込み中にならないので、次の予定か知らせが出るまで待つ
            if await requests > before, waits.count > count || s.model.notice != nil { return await settle() }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("取得が終わらない")
    }

    /// 取り消された予定も含めて、すべて起こす
    func resumeAll() { sleepers.indices.forEach(resume) }

    func clean() {
        visible = false
        auto.schedule()
        resumeAll()
        s.clean()
    }
}

private let soft = Board(name: "板", host: host, directory: "soft")
private let news = Board(name: "別の板", host: host, directory: "news")
private func listURL(_ board: Board) -> String { "https://\(host)/\(board.directory)/subject.txt" }
private func subjects(_ keys: [Int]) -> String { keys.map { "\(1_700_000_000 + $0).dat<>題\($0) (1)\n" }.joined() }
private func subjects(_ count: Int) -> String { subjects(Array(1...count)) }

@MainActor struct AutoRefreshTests {
    @Test func 設定は初めオンでオフは覚え戻すとオン() {
        let s = Screen(); defer { s.clean() }
        #expect(s.preferences.autoRefresh)
        s.preferences.autoRefresh = false
        let saved = Preferences(defaults: UserDefaults(suiteName: s.suite)!)
        #expect(!saved.autoRefresh)
        s.preferences.reset()
        #expect(s.preferences.autoRefresh)
    }

    @Test func 一覧は変化がなければ間隔を延ばしあれば15秒に戻す() async throws {
        let t = Timed(list: true); defer { t.clean() }
        try await t.select()
        #expect(t.waits.last == 15)
        for wait in [30.0, 60, 60] {
            try await t.fire()
            #expect(t.waits.last == wait)
        }
        await t.s.transport.set(listURL(soft), subjects(4))
        try await t.fire()
        #expect(t.waits.last == 15 && t.s.model.threads.count == 4)

        // 並びが変わっただけなら、変化に数えない
        await t.s.transport.set(listURL(soft), subjects([4, 3, 2, 1]))
        try await t.fire()
        #expect(t.waits.last == 30)
        t.s.now += 20
        await t.s.model.refresh()
        await t.settle()
        #expect(t.waits.last == 15)
    }

    @Test func 一覧は見えない間とオフの間は取らない() async throws {
        let t = Timed(list: true); defer { t.clean() }
        try await t.select()
        let before = await t.requests
        t.visible = false
        t.auto.schedule()
        #expect(t.isIdle)
        t.visible = true
        t.auto.screensAsleep = true
        #expect(t.isIdle)
        t.auto.screensAsleep = false
        t.s.preferences.autoRefresh = false
        try await t.s.wait { t.isIdle }
        t.s.now += 500
        t.resumeAll()
        await t.settle()
        #expect(await t.requests == before)
        t.s.preferences.autoRefresh = true
        try await t.s.wait { !t.isIdle }
    }

    @Test func 板を切り替えたら前の板は取らず板でなければ止まる() async throws {
        let t = Timed(list: true); defer { t.clean() }
        try await t.select(soft)
        try await t.fire()
        try await t.select(news)
        #expect(t.waits.last == 15)
        let before = await t.requests
        t.s.now += 500
        // 取り消した前の予定を起こしても、何も取らない
        try await t.fire()
        #expect(await t.s.transport.requests.dropFirst(before) == [listURL(news)])

        await t.s.model.select(.saved)
        try await t.s.wait { t.isIdle }
    }

    @Test func 一覧は続けて3回失敗したら止めて手動の成功で再開する() async throws {
        let t = Timed(list: true); defer { t.clean() }
        try await t.select()
        await t.s.transport.remove(listURL(soft))
        for wait in [30.0, 60] {
            try await t.fire()
            #expect(t.waits.last == wait && t.s.model.notice == nil)
        }
        try await t.fire()
        #expect(t.isIdle && t.s.model.threads.count == 3)
        #expect(t.s.model.notice == "スレ一覧の自動更新を止めました。インターネットに接続できません" && t.s.model.canRetry)

        await t.s.transport.set(listURL(soft), subjects(3))
        t.s.now += 300
        await t.s.model.retry()
        #expect(t.s.model.notice == nil)
        try await t.s.wait { !t.isIdle && t.waits.last == 15 }
    }

    @Test func スレと一覧は片方が止まってももう片方は続く() async throws {
        let s = Screen()
        let thread = Timed(screen: s), list = Timed(list: true, screen: s)
        defer { list.visible = false; list.auto.schedule(); list.resumeAll(); thread.clean() }
        try await list.select()
        try await thread.open()
        await s.transport.remove(listURL(soft))
        for _ in 0..<3 { try await list.fire() }
        #expect(list.isIdle && !thread.isIdle)
        try await thread.fire()
        #expect(!thread.isIdle && list.isIdle)

        await s.transport.set(listURL(soft), subjects(3))
        s.now += 300
        await s.model.refresh(list: true)
        try await s.wait { !list.isIdle }
        await s.transport.remove(datURL(viewA))
        for _ in 0..<3 { try await thread.fire() }
        #expect(thread.isIdle && !list.isIdle)
    }

    /// スレと一覧の両方が、通信が切れて止まった状態
    private func stoppedBoth(threadStatus: Int? = nil) async throws -> (Screen, thread: Timed, list: Timed) {
        let s = Screen()
        let thread = Timed(screen: s), list = Timed(list: true, screen: s)
        try await list.select()
        try await thread.open()
        await s.transport.remove(listURL(soft))
        if let threadStatus {
            await s.transport.setStatus(datURL(viewA), threadStatus)
        } else {
            await s.transport.remove(datURL(viewA))
        }
        for _ in 0..<3 { try await list.fire() }
        for _ in 0..<3 { try await thread.fire() }
        #expect(thread.isIdle && list.isIdle)
        if threadStatus == nil {
            #expect(s.model.notice == "スレとスレ一覧の自動更新を止めました。インターネットに接続できません" && s.model.canRetry)
        }
        s.now += 300
        return (s, thread, list)
    }

    private func clean(_ thread: Timed, _ list: Timed) {
        list.visible = false
        list.auto.schedule()
        list.resumeAll()
        thread.clean()
    }

    @Test func 両方止まったら再読み込みで両方を取り直して再開する() async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        await s.transport.set(listURL(soft), subjects(3))
        await s.transport.set(datURL(viewA), dat(3))
        await s.model.retry()
        try await s.wait { !thread.isIdle && !list.isIdle }
        #expect(s.model.notice == nil)
    }

    @Test(arguments: [true, false]) func 片方だけ成功したらもう片方の知らせを残す(listWorks: Bool) async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        if listWorks {
            await s.transport.set(listURL(soft), subjects(3))
        } else {
            await s.transport.set(datURL(viewA), dat(3))
        }
        await s.model.retry()
        try await s.wait { listWorks ? !list.isIdle : !thread.isIdle }
        #expect(listWorks ? thread.isIdle : list.isIdle)
        let left = "\(listWorks ? "スレ" : "スレ一覧")の自動更新を止めました。インターネットに接続できません"
        #expect(s.model.notice == left && s.model.canRetry)
        // 成功した方を手動で更新しても、残りの知らせは消えない
        s.now += 11
        await s.model.refresh(list: listWorks)
        #expect(s.model.notice == left)
        s.model.dismissNotice()
        #expect(s.model.notice == nil)
    }

    @Test func 片方が間隔待ちで断られても止まった知らせと再読み込みを残す() async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        await s.model.refresh(list: true)
        s.now += 4
        await s.transport.set(datURL(viewA), dat(3))
        await s.model.retry()
        try await s.wait { !thread.isIdle }
        #expect(s.model.notice == "スレ一覧の自動更新を止めました。インターネットに接続できません（あと 76 秒で更新できます）")
        #expect(s.model.canRetry)
        s.now += 100
        await s.transport.set(listURL(soft), subjects(3))
        await s.model.retry()
        try await s.wait { !list.isIdle }
        #expect(s.model.notice == nil)
    }

    @Test func 間隔待ちで断られても別の相手の失敗の知らせと再読み込みの相手は残す() async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        await s.model.refresh(list: true)
        s.model.dismissNotice()
        await s.model.start()
        s.now += 4
        await s.transport.set(datURL(viewA), dat(3))
        func menuRequests() async -> Int { await s.transport.requests.count { $0.hasSuffix("bbsmenu.json") } }
        let before = await menuRequests()
        // 板一覧はまた失敗し、一覧は間隔待ちで断られる
        await s.model.retry()
        #expect(s.model.notice == "インターネットに接続できません" && s.model.canRetry)
        await s.model.retry()
        #expect(await menuRequests() == before + 2)
        s.model.dismissNotice()
        #expect(s.model.notice == "スレ一覧の自動更新を止めました。インターネットに接続できません（あと 76 秒で更新できます）")
    }

    /// 板と開いたスレがある状態
    private func opened(_ s: Screen) async throws {
        await s.transport.set(listURL(soft), subjects(3))
        await s.transport.set(datURL(viewA), dat(3))
        await s.model.select(.board(soft))
        await s.model.open(viewA, host: host)
    }

    @Test func 自動更新が止まっても板一覧の失敗は残り再読み込みで取り直す() async throws {
        let s = Screen(); defer { s.clean() }
        try await opened(s)
        await s.model.start()
        for isList in [false, true] {
            s.model.autoRefreshStopped(URLError(.notConnectedToInternet), list: isList)
            #expect(s.model.notice == "インターネットに接続できません" && s.model.canRetry)
        }
        s.now += 100
        let before = await s.transport.requests.count
        await s.model.retry()
        let retried = await s.transport.requests.dropFirst(before)
        #expect(retried.count == 3 && retried.contains { $0.hasSuffix("bbsmenu.json") })
    }

    @Test func 自動更新が止まっても保存の失敗の知らせは残る() async throws {
        let s = Screen(); defer { s.clean() }
        // 保存先をファイルにして、書けなくする
        try Data().write(to: s.folder)
        try await opened(s)
        let shown = try #require(s.model.notice)
        #expect(shown.hasPrefix("保存できませんでした"))
        for isList in [false, true] {
            s.model.autoRefreshStopped(URLError(.notConnectedToInternet), list: isList)
            #expect(s.model.notice == shown)
        }
    }

    @Test(arguments: [true, false])
    func 自動更新が止まると自分の失敗と待ちの知らせは消える(isList: Bool) async throws {
        let s = Screen(); defer { s.clean() }
        try await opened(s)
        let stopped = "\(isList ? "スレ一覧" : "スレ")の自動更新を止めました。インターネットに接続できません"
        let url = isList ? listURL(soft) : datURL(viewA)
        await s.transport.remove(url)
        s.now += 11
        await s.model.refresh(list: isList)
        #expect(s.model.notice == "インターネットに接続できません")
        s.model.autoRefreshStopped(URLError(.notConnectedToInternet), list: isList)
        #expect(s.model.notice == stopped)

        s.now += 4
        await s.model.refresh(list: isList)
        #expect(s.model.notice == "あと 6 秒で更新できます")
        s.model.autoRefreshStopped(URLError(.notConnectedToInternet), list: isList)
        #expect(s.model.notice == stopped)
    }

    @Test func 止まっていても板一覧の読み込み失敗を出す() async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        await s.model.start()
        #expect(s.model.notice == "インターネットに接続できません" && s.model.canRetry)
    }

    @Test func 止まった理由は相手ごとに出す() async throws {
        let (s, thread, list) = try await stoppedBoth(threadStatus: 503); defer { clean(thread, list) }
        let threadText = "スレの自動更新を止めました。読み込めませんでした（503）"
        #expect(s.model.notice == threadText + "。スレ一覧の自動更新を止めました。インターネットに接続できません")
        // 後で止まった一覧の理由を、残ったスレに付けない
        await s.transport.set(listURL(soft), subjects(3))
        await s.model.refresh(list: true)
        #expect(s.model.notice == threadText)
    }

    @Test func スレや板を切り替えたら前の相手の知らせを外す() async throws {
        let (s, thread, list) = try await stoppedBoth(); defer { clean(thread, list) }
        await s.transport.set(datURL(viewB), dat(2))
        await s.model.open(viewB, host: host)
        #expect(s.model.notice == "スレ一覧の自動更新を止めました。インターネットに接続できません")
        await s.transport.set(listURL(news), subjects(2))
        await s.model.select(.board(news))
        #expect(s.model.notice == nil)
    }

    @Test(arguments: [true, false], [11.0, 4])
    func 自動の取得が間隔を測る間の手動の更新を落とさない(isList: Bool, passed: Double) async throws {
        let t = Timed(list: isList); defer { t.clean() }
        if isList { try await t.select() } else { try await t.open() }
        let model: AppModel = t.s.model
        let url = isList ? listURL(soft) : datURL(viewA)
        await t.s.transport.remove(url)
        t.s.now += 11
        await model.refresh(list: isList)
        await t.s.transport.set(url, isList ? subjects(3) : dat(3))
        t.s.now += passed
        let before = await t.requests
        // 自動は失敗の後 30 秒あける。手動は 10 秒
        let auto = Task.immediate { isList ? await model.autoRefreshList() : await model.autoRefresh() }
        await model.refresh(list: isList)
        _ = await auto.value
        if passed > 10 {
            #expect(await t.requests == before + 1 && model.notice == nil)
        } else {
            #expect(await t.requests == before && model.notice == "あと 6 秒で更新できます")
        }
        #expect(!model.isLoading)
    }

    @Test func 自動の取得が間隔を測る間に板を選んだら空の理由を出す() async throws {
        let s = Screen(); defer { s.clean() }
        let model: AppModel = s.model
        await model.select(.board(soft))
        s.now += 4
        let auto = Task.immediate { await model.autoRefreshList() }
        await model.select(.board(soft))
        _ = await auto.value
        #expect(model.notice == "インターネットに接続できません" && model.canRetry)
    }

    @Test func 一覧の自動の取得は読み込み中を出さず手動を重ねたら出す() async throws {
        let t = Timed(list: true); defer { t.clean() }
        try await t.select()
        await t.s.transport.hold(listURL(soft))
        t.s.now += 60
        t.resumeAll()
        await t.s.transport.waitFor(listURL(soft))
        #expect(!t.s.model.isLoading)
        await t.s.model.refresh()
        #expect(t.s.model.isLoading)
        await t.s.transport.remove(listURL(soft))
        await t.s.transport.release(listURL(soft))
        try await t.s.wait { !t.s.model.isLoading && t.s.model.notice == "インターネットに接続できません" }
    }

    @Test func スレの自動の取得は読み込み中を出さず重ねず手動を重ねたら出して失敗を知らせる() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        let model: AppModel = t.s.model
        await t.s.transport.hold(datURL(viewA))
        t.s.now += 30
        let auto = Task { await model.autoRefresh() }
        await t.s.transport.waitFor(datURL(viewA))
        #expect(!model.isLoading && !model.isLoadingThread && !model.isLoading(viewA))
        let before = await t.requests
        _ = await model.autoRefresh()
        #expect(await t.requests == before)
        await model.refresh()
        #expect(model.isLoading && model.isLoadingThread && model.isLoading(viewA))
        #expect(await t.requests == before)
        await t.s.transport.remove(datURL(viewA))
        await t.s.transport.release(datURL(viewA))
        _ = await auto.value
        #expect(!model.isLoading && model.notice == "インターネットに接続できません" && model.canRetry)

        await t.s.transport.set(datURL(viewA), dat(3))
        await t.s.transport.hold(datURL(viewA))
        t.s.now += 30
        let manual = Task { await model.refresh() }
        await t.s.transport.waitFor(datURL(viewA))
        #expect(model.isLoading && model.isLoadingThread)
        await t.s.transport.release(datURL(viewA))
        await manual.value
        #expect(!model.isLoading)
    }

    @Test(arguments: [viewA, viewB]) func 返信の確認も読み込み中を出さない(id: ThreadID) async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        let model: AppModel = t.s.model
        await t.s.transport.set(datURL(id), dat(3))
        await t.s.transport.hold(datURL(id))
        t.s.now += 300
        let check = Task { await model.checkReplies(id, host: host) }
        await t.s.transport.waitFor(datURL(id))
        #expect(!model.isLoading && !model.isLoading(id))
        await t.s.transport.release(datURL(id))
        _ = await check.value
    }

    @Test func 新着がなければスレ一覧とレスの行を作り直さない() async throws {
        let m = Main(); defer { m.clean() }
        let list = m.controller.threadList
        // 勢いが時刻で変わる大きさのレス数
        let busy = (1...3).map { "\(1_700_000_000 + $0).dat<>題\($0) (100000)\n" }.joined()
        list.loadViewIfNeeded()
        await m.transport.set(listURL(soft), busy)
        await m.model.select(.board(soft))
        try await m.open(3)
        try await m.wait { list.rows.count == 3 && list.table.selectedRow >= 0 }
        for _ in 0..<50 { await Task.yield() }
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        let cell = try #require(list.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        nonisolated(unsafe) var edits = 0
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification, object: m.posts.text.textStorage, queue: nil
        ) { _ in edits += 1 }
        defer { NotificationCenter.default.removeObserver(observer) }
        let requests = await m.transport.requests.count
        // 勢いが変わるだけの時間がたっている
        m.now += 10_000_000
        _ = await m.model.autoRefresh()
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(await m.transport.requests.count == requests + 1)
        #expect(list.table.view(atColumn: 0, row: 0, makeIfNecessary: false) === cell && edits == 0)
    }

    @Test func 一覧は差分がなければ描き直さない() async throws {
        let m = Main(); defer { m.clean() }
        let list = m.controller.threadList
        // 勢いが時刻で変わる大きさのレス数
        let busy = (1...3).map { "\(1_700_000_000 + $0).dat<>題\($0) (100000)\n" }.joined()
        list.loadViewIfNeeded()
        await m.transport.set(listURL(soft), busy)
        await m.model.select(.board(soft))
        try await m.wait { list.rows.count == 3 }
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        let cell = try #require(list.table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        // 勢いが変わるだけの時間がたっても、同じ内容なら作り直さない
        m.now += 10_000_000
        _ = await m.model.autoRefreshList()
        for _ in 0..<50 { await Task.yield() }
        #expect(await m.transport.requests.count == 2)
        #expect(list.table.view(atColumn: 0, row: 0, makeIfNecessary: false) === cell)
    }

    @Test func 更新で並び順が変わっても選択と見ている位置は動かない() async throws {
        let m = Main(); defer { m.clean() }
        let list = m.controller.threadList
        list.loadViewIfNeeded()
        m.preferences.threadSort = .count
        func body(_ counts: (Int) -> Int) -> String {
            (1...60).map { "\(1_700_000_000 + $0).dat<>題\($0) (\(counts($0)))\n" }.joined()
        }
        await m.transport.set(listURL(soft), body { 100 - $0 })
        let id = ThreadID(board: "soft", key: "1700000030")!
        await m.transport.set(datURL(id), dat(2))
        await m.model.select(.board(soft))
        await m.model.open(id, host: host)
        try await m.wait { list.rows.count == 60 && list.table.selectedRow >= 0 }
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(list.table.enclosingScrollView)
        func row(_ number: Int) -> Int { list.rows.firstIndex { $0.title == "題\(number)" }! }
        func gap(_ number: Int) -> CGFloat { list.table.rect(ofRow: row(number)).minY - scroll.contentView.bounds.minY }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: list.table.rect(ofRow: row(20)).minY + 5 - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        // 画面と同じく、見えている行の高さを決めてから測る
        m.controller.window?.displayIfNeeded()
        let seen = gap(20), before = row(20)
        // 下の方のスレが伸びて、見ている行より上へ来る
        await m.transport.set(listURL(soft), body { $0 > 50 ? 500 + $0 : 100 - $0 })
        m.now += 16
        _ = await m.model.autoRefreshList()
        try await m.wait { row(20) == before + 10 }
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(100))
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        m.controller.window?.displayIfNeeded()
        #expect(abs(gap(20) - seen) < 1)
        #expect(list.table.selectedRow >= 0 && list.rows[list.table.selectedRow].id == id && m.model.thread?.id == id)
    }

    @Test func 一覧を取り直しても選択と絞り込みと見ている位置を保つ() async throws {
        let m = Main(); defer { m.clean() }
        let list = m.controller.threadList
        list.loadViewIfNeeded()
        m.preferences.threadSort = .number
        await m.transport.set(listURL(soft), subjects(Array(1...60)))
        let id = ThreadID(board: "soft", key: "1700000030")!
        await m.transport.set(datURL(id), dat(2))
        await m.model.select(.board(soft))
        m.model.filter = "題"
        await m.model.open(id, host: host)
        try await m.wait { list.rows.count == 60 && list.table.selectedRow == 29 }
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        let scroll = try #require(list.table.enclosingScrollView)
        func top() -> CGFloat { scroll.contentView.bounds.minY }
        func gap(_ number: Int) -> CGFloat {
            let row = list.rows.firstIndex { $0.title == "題\(number)" }!
            return list.table.rect(ofRow: row).minY - top()
        }
        let start = top()

        // 一番上を見ていれば、上に増えても一番上のまま
        await m.transport.set(listURL(soft), subjects([61] + Array(1...60)))
        m.now += 16
        _ = await m.model.autoRefreshList()
        try await m.wait { list.rows.count == 61 }
        #expect(top() == start && list.table.selectedRow == 30)

        scroll.contentView.scroll(to: NSPoint(x: 0, y: list.table.rect(ofRow: 20).minY + 5 - scroll.contentInsets.top))
        scroll.reflectScrolledClipView(scroll.contentView)
        // 画面と同じく、見えている行の高さを決めてから測る
        m.controller.window?.displayIfNeeded()
        let seen = gap(20), requests = await m.transport.requests.count
        await m.transport.set(listURL(soft), subjects([63, 62, 61] + Array(1...60)))
        m.now += 16
        _ = await m.model.autoRefreshList()
        try await m.wait { list.rows.count == 63 }
        for _ in 0..<50 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(100))
        m.controller.window?.contentView?.layoutSubtreeIfNeeded()
        m.controller.window?.displayIfNeeded()
        #expect(abs(gap(20) - seen) < 1)
        #expect(list.table.selectedRow == 32 && m.model.thread?.id == id && m.model.filter == "題")
        // スレは取り直さない
        #expect(await m.transport.requests.count == requests + 1)
    }

    @Test func 新着がなければ間隔を延ばしあれば設定の秒数に戻す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        #expect(t.waits.last == 5)
        for wait in [10.0, 20, 40, 60, 60] {
            try await t.fire()
            #expect(t.waits.last == wait)
        }
        await t.s.transport.set(datURL(viewA), dat(5))
        try await t.fire()
        #expect(t.waits.last == 5 && t.s.model.thread?.posts.count == 5)
    }

    @Test func 間隔の設定を変えるとすぐ予定を作り直し手動もその間隔で取れる() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        t.s.preferences.refreshInterval = 2
        try await t.s.wait { t.waits.last == 2 }
        var before = await t.requests
        t.s.now += 1
        await t.s.model.refresh()
        #expect(await t.requests == before && t.s.model.notice == "あと 1 秒で更新できます")
        t.s.now += 1
        await t.s.model.refresh()
        #expect(await t.requests == before + 1 && t.s.model.notice == nil)

        t.s.preferences.refreshInterval = 1
        try await t.s.wait { t.waits.last == 1 }
        await t.settle()
        await t.s.transport.hold(datURL(viewA))
        before = await t.requests
        t.s.now += 1
        t.resumeAll()
        await t.s.transport.waitFor(datURL(viewA))
        // 前の取得が終わるまで、予定が起きても次を始めない
        for _ in 0..<3 {
            t.s.now += 1
            t.auto.schedule()
            await t.settle()
            t.resumeAll()
            await t.settle()
        }
        #expect(await t.requests == before + 1)
        await t.s.transport.release(datURL(viewA))
    }

    @Test func 失敗の後は設定が1秒でも30秒より短く繰り返さない() async throws {
        let t = Timed(); defer { t.clean() }
        t.s.preferences.refreshInterval = 1
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        t.s.now += 1
        #expect(await t.s.model.checkReplies(viewA, host: host) == false)
        let before = await t.requests
        // 返信の確認の失敗は数えないが、自動の取得は 30 秒あける
        t.s.now += 29
        _ = await t.s.model.autoRefresh()
        #expect(await t.requests == before)
        t.s.now += 1
        _ = await t.s.model.autoRefresh()
        #expect(await t.requests == before + 1)
        try await t.s.wait { t.waits.last == 60 }
    }

    @Test func 手動で更新したらそこから数え直す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        try await t.fire()
        #expect(t.waits.last == 10)
        t.s.now += 20
        await t.s.model.refresh()
        await t.settle()
        #expect(t.waits.last == 5)
    }

    @Test func 続けて3回失敗したら止めて1回だけ知らせ手動の成功で再開する() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        for wait in [60.0, 120] {
            try await t.fire()
            #expect(t.waits.last == wait && t.s.model.notice == nil)
        }
        try await t.fire()
        #expect(t.isIdle && t.s.preferences.autoRefresh)
        #expect(t.s.model.notice == "スレの自動更新を止めました。インターネットに接続できません" && t.s.model.canRetry)
        t.auto.schedule()
        #expect(t.isIdle)

        await t.s.transport.set(datURL(viewA), dat(3))
        t.s.now += 300
        await t.s.model.retry()
        #expect(!t.isIdle && t.s.model.notice == nil)
        try await t.s.wait { t.waits.last == 5 }
    }

    @Test func 自動の更新が成功したら前の失敗の知らせを消す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        t.s.now += 11
        await t.s.model.refresh()
        #expect(t.s.model.notice != nil)
        await t.s.transport.set(datURL(viewA), dat(3))
        try await t.s.wait { t.waits.last == 60 }
        try await t.fire()
        #expect(t.s.model.notice == nil)
    }

    @Test func 過去ログと1000レスでは止まる() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.setStatus(datURL(viewA), 404)
        try await t.fire()
        #expect(t.s.model.thread?.isGone == true && t.isIdle)

        await t.s.transport.set(datURL(viewB), dat(1000) { "\($0)" })
        await t.s.model.open(viewB, host: host)
        #expect(t.s.model.thread?.posts.count == 1000)
        t.auto.schedule()
        #expect(t.isIdle)
    }

    @Test func 見えない間は待たず見えたら過ぎていればすぐ取る() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        t.visible = false
        t.auto.schedule()
        #expect(t.isIdle)
        t.s.now += 2
        t.visible = true
        t.auto.schedule()
        try await t.s.wait { t.waits.last == 3 }

        t.auto.screensAsleep = true
        #expect(t.isIdle)
        t.s.now += 100
        t.auto.screensAsleep = false
        try await t.s.wait { t.waits.last == 0 }
    }

    @Test func 返信の確認が取得中で取れなくても予定は残る() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        t.s.now += 30
        await t.s.transport.hold(datURL(viewA))
        let check = Task { await t.s.model.checkReplies(viewA, host: host) }
        await t.s.transport.waitFor(datURL(viewA))
        let count = t.waits.count
        t.resumeAll()
        await t.settle()
        // 待ち0で回り続けず、間隔をあけた予定が1つだけできる
        #expect(!t.isIdle && t.waits.count == count + 1 && t.waits.last == 5)
        await t.s.transport.remove(datURL(viewA))
        await t.s.transport.release(datURL(viewA))
        #expect(await check.value == false)
        #expect(!t.isIdle)
    }

    @Test func 時計が戻っても間隔より長く待たない() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        let count = t.waits.count
        t.s.now -= 3600
        t.auto.schedule()
        try await t.s.wait { t.waits.count > count }
        #expect(t.waits.last == 5)
    }

    @Test func スレを切り替えたら前のスレの予定は残らない() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open(3, viewA)
        try await t.fire()
        t.s.now += 1
        try await t.open(2, viewB)
        #expect(t.waits.last == 5)
        let before = await t.requests
        t.s.now += 200
        // 取り消した前の予定を起こしても、何も取らない
        try await t.fire()
        #expect(await t.s.transport.requests.dropFirst(before) == [datURL(viewB)])
    }

    @Test func 失敗の間隔の待ちが残っていても予定は途切れない() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        for wait in [11.0, 11, 21] {
            t.s.now += wait
            await t.s.model.refresh()
        }
        try await t.open(2, viewB)
        await t.s.model.open(viewA, host: host)
        try await t.s.wait { t.s.model.thread?.id == viewA && t.waits.last == 5 }
        await t.settle()
        let count = t.waits.count, before = await t.requests
        t.s.now += 5
        t.resumeAll()
        try await t.s.wait { t.waits.count > count }
        #expect(await t.requests == before && !t.isIdle)
    }

    @Test func オフの間の失敗は数えない() async throws {
        let t = Timed(on: false); defer { t.clean() }
        await t.s.model.open(viewA, host: host)
        for wait in [11.0, 11, 21] {
            t.s.now += wait
            await t.s.model.refresh()
        }
        t.s.preferences.autoRefresh = true
        try await t.s.wait { !t.isIdle }
    }

    @Test func オフなら予定がなくオンにすると始まる() async throws {
        let t = Timed(on: false); defer { t.clean() }
        await t.s.transport.set(datURL(viewA), dat(3))
        await t.s.model.open(viewA, host: host)
        #expect(t.isIdle && t.waits.isEmpty)
        t.s.preferences.autoRefresh = true
        try await t.s.wait { t.waits.last == 5 }
        t.s.preferences.autoRefresh = false
        try await t.s.wait { t.isIdle }
    }
}

@MainActor struct AutoScrollTests {
    /// 自動スクロールがオンで、末尾を見ている状態
    private func screen(_ count: Int = 30, tree: Bool = false) async throws -> (Screen, () -> [CGFloat]) {
        let s = Screen()
        s.preferences.showsTree = tree
        var moved: [CGFloat] = []
        s.controller.reducesMotion = { false }
        s.controller.animate = { scroll, y, done in
            moved.append(y)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            done()
        }
        await s.transport.set(datURL(viewA), dat(count))
        try await s.open(viewA, count: count)
        if tree { s.scroll(to: s.controller.text.frame.height - s.height) } else { s.controller.follow() }
        moved = []
        return (s, { moved })
    }

    private func arrive(_ s: Screen, _ count: Int = 40) async throws {
        await s.transport.set(datURL(viewA), dat(count))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == count }
    }

    private func bottom(_ s: Screen) -> CGFloat { s.controller.text.frame.height - s.height }

    @Test func 末尾を見ていれば新着まで滑らかに動き既読が進む() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.readWait = {}
        try await arrive(s)
        #expect(moved() == [bottom(s)] && s.y == bottom(s))
        try await s.wait { s.readUpTo == 40 }
    }

    @Test func 視差効果を減らすなら動きを付けずに移る() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.reducesMotion = { true }
        try await arrive(s)
        #expect(moved().isEmpty && s.y == bottom(s))
    }

    private func wheel(_ s: Screen, _ delta: Int32) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)!
        s.controller.scroll.scrollWheel(with: NSEvent(cgEvent: event)!)
    }

    private func live(_ s: Screen, to y: CGFloat) {
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: s.controller.scroll)
        s.scroll(to: y)
        NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: s.controller.scroll)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: s.controller.scroll)
    }

    private func key(_ s: Screen, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                  windowNumber: s.window.windowNumber, context: nil, characters: " ",
                                                  charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code))
        s.controller.text.keyDown(with: event)
    }

    @Test func ホイールで上へ動かすとオフになり付いていかず戻ってもオンにしない() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        #expect(s.controller.isFollowing)
        wheel(s, -50)
        #expect(s.controller.isFollowing, "下端の行き過ぎ")
        wheel(s, 50)
        #expect(!s.controller.isFollowing)
        s.scroll(to: bottom(s))
        let y = s.y
        try await arrive(s)
        #expect(!s.controller.isFollowing && moved().isEmpty && abs(s.y - y) < 1)
    }

    @Test func 上端では上へ回してもオフにしない() async throws {
        let (s, _) = try await screen(2); defer { s.clean() }
        #expect(s.y == 0)
        wheel(s, 50)
        live(s, to: -30)
        #expect(s.controller.isFollowing)
    }

    @Test func スクロールバーやトラックパッドで上へ動かすとオフになる() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        live(s, to: bottom(s) + 40)
        live(s, to: bottom(s))
        #expect(s.controller.isFollowing, "下端の跳ね返り")
        live(s, to: bottom(s) - 200)
        #expect(!s.controller.isFollowing)
    }

    @Test(arguments: [(126, false), (116, false), (115, false), (49, true)] as [(UInt16, Bool)])
    func 上へ動くキーでオフになる(code: UInt16, shift: Bool) async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        try key(s, 121)
        try key(s, 49)
        #expect(s.controller.isFollowing)
        try key(s, code, shift ? .shift : [])
        #expect(!s.controller.isFollowing)
    }

    @Test(arguments: [false, true]) func 別のレスへ移るとオフになる(unread: Bool) async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(30) { $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        try await s.open(viewA, count: 30)
        s.controller.follow()
        if unread {
            s.model.markRead(upTo: 30)
            await s.transport.set(datURL(viewA), dat(40))
            s.now += 11
            await s.model.refresh()
            try await s.wait { s.controller.divider != nil }
            #expect(s.controller.isFollowing)
            s.controller.jumpToFirstUnread()
        } else {
            #expect(s.controller.isFollowing)
            s.click(">>1")
        }
        #expect(!s.controller.isFollowing)
    }

    @Test func 別のスレを開くとオフになり戻ってもオフ() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewB, count: 2)
        #expect(!s.controller.isFollowing)
        try await s.open(viewA, count: 30)
        #expect(!s.controller.isFollowing)
    }

    @Test func ツリーに切り替えるとオフになり番号順に戻してもオフ() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        s.preferences.showsTree = true
        try await s.wait { !s.controller.isFollowing }
        s.preferences.showsTree = false
        try await Task.sleep(for: .milliseconds(50))
        #expect(!s.controller.isFollowing)
    }

    @Test func 新着と幅の変更と文字の大きさと欄の開閉ではオフにしない() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        func layout() async throws {
            s.controller.view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            #expect(s.controller.isFollowing)
        }
        try await arrive(s)
        try await layout()
        s.window.setContentSize(NSSize(width: 420, height: 700))
        try await layout()
        s.preferences.fontSize = 24
        try await layout()
        s.preferences.fontSize = 12
        try await layout()
        s.controller.openCompose()
        try await layout()
        for text in [String(repeating: "行\n", count: 8), ""] {
            s.controller.composer.body.string = ""
            s.controller.composer.body.insertText(text, replacementRange: NSRange(location: 0, length: 0))
            try await layout()
        }
        s.controller.closeCompose()
        try await layout()
    }

    @Test func 選択の間はオンのまま待ち次の新着で追いつき入力の間は待たない() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        var count = 30
        func arrives(moves: Bool, following: Bool = true) async throws {
            let before = moved().count
            count += 5
            try await arrive(s, count)
            #expect(s.controller.isFollowing == following)
            #expect(moved().count == before + (moves ? 1 : 0), "\(count)")
            if moves { #expect(abs(s.y - bottom(s)) < 1) }
        }
        s.controller.text.setSelectedRange(NSRange(location: 0, length: 3))
        try await arrives(moves: false)
        s.controller.text.setSelectedRange(NSRange(location: 0, length: 0))
        try await arrives(moves: true)

        s.controller.openCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        s.controller.composer.body.insertText("書きかけ", replacementRange: NSRange(location: 0, length: 0))
        s.controller.view.layoutSubtreeIfNeeded()
        try await arrives(moves: true)
        s.controller.closeCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        try await arrives(moves: true)

        s.controller.stopFollowing()
        try await arrives(moves: false, following: false)
    }

    @Test func 移っている途中で上へ動かすとオフにして引き戻さない() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        var finish: (@MainActor () -> Void)?
        var stopped = false
        s.controller.animate = { _, _, done in finish = done }
        s.controller.stopAnimation = { _ in stopped = true }
        try await arrive(s)
        wheel(s, 50)
        let y = s.y
        finish?()
        #expect(!s.controller.isFollowing && stopped && s.y == y)
    }

    // 長いスレでは、動きの途中で高さの見積もりが変わり、目標からずれて終わることがある
    @Test func 動きがずれた位置で終わっても末尾へ直す() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        s.controller.animate = { scroll, y, done in
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y / 2))
            done()
        }
        try await arrive(s)
        #expect(s.controller.isFollowing && abs(s.y - bottom(s)) < 1, "\(s.y) \(bottom(s))")
    }

    @Test func 移っている途中でもう一度押すとその場で止まる() async throws {
        let (s, _) = try await screen(); defer { s.clean() }
        var finish: (@MainActor () -> Void)?
        var stopped = false
        s.controller.animate = { _, _, done in finish = done }
        s.controller.stopAnimation = { _ in stopped = true }
        try await arrive(s)
        let y = s.y
        s.controller.stopFollowing()
        finish?()
        #expect(stopped && s.y == y)
    }

    @Test func 読み込み中に押しても新着の境目へ戻さず末尾を追いかける() async throws {
        let s = Screen(); defer { s.clean() }
        s.controller.reducesMotion = { true }
        await s.transport.set(datURL(viewA), dat(30))
        try await s.open(viewA, count: 30)
        s.model.markRead(upTo: 30)
        s.controller.follow()
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 40 && abs(s.y - bottom(s)) < 1 }
        #expect(s.controller.isFollowing)
    }

    @Test func 開いていないスレと読み込み前はオンにならない() {
        let s = Screen(); defer { s.clean() }
        s.controller.follow()
        #expect(!s.controller.canFollow && !s.controller.isFollowing)
    }

    @Test func 書き込み欄にフォーカスがあっても本文が空なら付いていく() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.openCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        #expect(s.window.firstResponder === s.controller.composer.body)
        s.scroll(to: bottom(s))
        try await arrive(s)
        #expect(moved() == [bottom(s)])
    }

    @Test func ポップアップが出ている間は動かさない() async throws {
        let s = Screen(); defer { s.clean() }
        s.controller.reducesMotion = { true }
        await s.transport.set(datURL(viewA), dat(30) { $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        try await s.open(viewA, count: 30)
        s.controller.follow()
        s.controller.select(post: 30)
        s.controller.showReferences()
        #expect(s.controller.popover != nil)
        let y = s.y
        await s.transport.set(datURL(viewA), dat(40) { $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 40 }
        #expect(abs(s.y - y) < 1 && s.controller.isFollowing)
        s.controller.closePopover()
        await s.transport.set(datURL(viewA), dat(45))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 45 && abs(s.y - bottom(s)) < 1 }
    }

    @Test func ツリーで選択中に自動で届いた新着は選択が外れるまで組み直さない() async throws {
        let (s, _) = try await screen(tree: true); defer { s.clean() }
        let text = s.controller.text
        text.setSelectedRange(NSRange(location: 0, length: 3))
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 31
        _ = await s.model.autoRefresh()
        #expect(s.model.thread?.posts.count == 40)
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.controller.ranges.count == 30 && text.selectedRange().length == 3)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        try await s.wait { s.controller.ranges.count == 40 }

        // 手動の更新は、選んでいてもすぐ出す
        text.setSelectedRange(NSRange(location: 0, length: 3))
        try await arrive(s, 45)
    }

    @Test func 選択で反映を待っている返信へも通知から移る() async throws {
        let (s, _) = try await screen(tree: true); defer { s.clean() }
        let text = s.controller.text
        text.setSelectedRange(NSRange(location: 0, length: 3))
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 31
        _ = await s.model.autoRefresh()
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.controller.ranges.count == 30)
        s.controller.jump(to: 40, in: viewA)
        try await s.wait { s.controller.selectedPost == 40 }
        #expect(s.controller.ranges.count == 40 && text.selectedRange().length == 0)
    }

    @Test func 組み直しを何十回続けても読んでいた位置がずれない() async throws {
        let (s, _) = try await screen(tree: true); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        for count in 31...70 { try await arrive(s, count) }
        #expect(abs(s.gap(20) - 5) < 0.3, "\(s.gap(20))")
    }
}
