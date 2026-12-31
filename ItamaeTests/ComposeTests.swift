import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private let a = ThreadID(board: "soft", key: "1700000001")!
private let b = ThreadID(board: "soft", key: "1700000002")!
private let postURL = "https://egg.5ch.io/test/bbs.cgi"
private let listHost = "egg.5ch.io"

private func pageURL(_ id: ThreadID) -> String { "https://egg.5ch.io/test/read.cgi/soft/\(id.key)/l1" }

private func form(_ id: ThreadID) -> String {
    """
    <form method="POST" action="//egg.5ch.io/test/bbs.cgi">
    <input type="hidden" name="bbs" value="soft"><input type="hidden" name="key" value="\(id.key)">
    <input type="hidden" name="time" value="1"><input type="submit" name="submit" value="書き込む"></form>
    """
}

private let success = "<title>書きこみました。</title>"
private let failure = "<title>ＥＲＲＯＲ！</title><body>ＥＲＲＯＲ：本文が長すぎます！<br>&lt;b&gt;</body>"
private func confirmPage(_ id: ThreadID) -> String {
    "<title>■ 書き込み確認 ■</title><body>投稿確認<br>全文を読んでください\(form(id))</body>"
}

/// 偽の通信。`hold` した URL は `release` まで返さない
private actor Server: HTTPTransport {
    private var bodies: [String: String] = [:]
    private var held: Set<String> = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private(set) var requests: [URLRequest] = []
    private var statuses: [String: Int] = [:]
    private var headers: [String: [String: String]] = [:]

    var posts: [URLRequest] { requests.filter { $0.httpMethod == "POST" } }
    var datCount: Int { requests.count { $0.url!.path.hasSuffix(".dat") } }

    func set(_ url: String, _ body: String) { bodies[url] = body }
    func setStatus(_ url: String, _ status: Int) { statuses[url] = status }
    func setHeaders(_ url: String, _ values: [String: String]) { headers[url] = values }
    func hold(_ url: String) { held.insert(url) }
    func release(_ url: String) {
        held.remove(url)
        waiting.removeValue(forKey: url)?.resume()
    }
    func waitFor(_ url: String) async {
        while waiting[url] == nil { await Task.yield() }
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        requests.append(request)
        if held.contains(url) { await withCheckedContinuation { waiting[url] = $0 } }
        guard let body = bodies[url] else { throw URLError(.notConnectedToInternet) }
        let response = HTTPURLResponse(url: request.url!, statusCode: statuses[url] ?? 200, httpVersion: nil,
                                       headerFields: headers[url] ?? [:])!
        return (CP932.encode(body), response)
    }
}

@MainActor private final class Fixture {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let server = Server()
    let preferences: Preferences
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var slept: [Duration] = []
    /// 待っている間に起こすこと
    var whileSleeping: () async -> Void = {}
    private(set) var model: AppModel!

    init() {
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        model = AppModel(directory: folder, transport: server, preferences: preferences, version: "0.1.0",
                         now: { [weak self] in self?.now ?? Date() })
        model.sleep = { [weak self] duration in
            self?.slept.append(duration)
            self?.now += Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
            await self?.whileSleeping()
        }
    }

    /// 2つのスレを読めるようにして、`a` を開く
    func open() async {
        for id in [a, b] {
            await server.set(datURL(id), "name<><>date<>body<>題\(id.key)\n")
            await server.set(pageURL(id), form(id))
        }
        await server.set(postURL, success)
        await model.open(a, host: listHost)
    }

    func write(_ message: String, to id: ThreadID = a) {
        model.setDraft(Draft(name: "名", mail: "sage", message: message), for: id)
    }

    func clean() {
        model.flush()
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor struct PostingTests {
    @Test func 成功したら本文だけを消し間隔を待ってから1回だけ更新する() async throws {
        let f = Fixture(); defer { f.clean() }
        f.preferences.refreshInterval = 10
        await f.open()
        f.write("本文")
        f.now += 3
        await f.model.submitDraft()
        #expect(f.model.posting == .idle)
        #expect(f.model.draft(for: a) == Draft(name: "名", mail: "sage", message: ""))
        #expect(await f.server.posts.count == 1)
        #expect(f.slept.count == 1 && f.slept[0] >= .seconds(7) && f.slept[0] < .seconds(8))
        #expect(await f.server.datCount == 2)
        #expect(await f.server.requests.last?.url?.absoluteString == datURL(a))
    }

    @Test func スレの自動の取得が走っていたら終わるのを待ってから更新する() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        f.now += 30
        await f.server.hold(datURL(a))
        let auto = Task { await f.model.autoRefresh() }
        await f.server.waitFor(datURL(a))
        let task = Task { await f.model.submitDraft() }
        for _ in 0..<500 where await f.server.posts.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        f.now += 11
        await f.server.release(datURL(a))
        _ = await auto.value
        await task.value
        #expect(await f.server.datCount == 3)
    }

    @Test func 待つ間に別のスレへ移ったら更新しない() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        f.whileSleeping = { await f.model.open(b, host: listHost) }
        await f.model.submitDraft()
        #expect(f.model.thread?.id == b)
        // a を開いたときと b を開いたときの2回だけ
        #expect(await f.server.datCount == 2)
    }

    @Test func 失敗と不明では下書きが残り自動で送り直さない() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")

        await f.server.set(postURL, failure)
        await f.model.submitDraft()
        #expect(f.model.posting == .failed("ＥＲＲＯＲ：本文が長すぎます！\n<b>"))

        await f.server.set(postURL, "<title>?</title>")
        await f.model.submitDraft()
        #expect(f.model.posting == .unknown)

        #expect(f.model.draft(for: a).message == "本文")
        #expect(await f.server.posts.count == 2)
        #expect(f.slept.isEmpty)
    }

    @Test func 送る前の失敗は送らず理由を出す() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.set(pageURL(a), "<title>no form</title>")
        await f.model.submitDraft()
        #expect(f.model.posting == .failed("書き込みのフォームが見つかりません"))
        #expect(await f.server.posts.isEmpty)
        #expect(f.model.draft(for: a).message == "本文")
    }

    @Test func 確認画面は同意したときだけ送り直し下書きは残る() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.set(postURL, confirmPage(a))

        // 確認の状態でなければ送らない
        await f.model.confirmPost()
        #expect(await f.server.requests.count { $0.url!.path.hasSuffix("bbs.cgi") } == 0)

        await f.model.submitDraft()
        guard case .confirm(let message, _) = f.model.posting else { Issue.record("確認にならない"); return }
        #expect(message.hasPrefix("投稿確認\n全文を読んでください"))
        #expect(f.model.draft(for: a).message == "本文")
        // 確認の間は送信し直さない
        await f.model.submitDraft()
        #expect(await f.server.posts.count == 1)

        f.model.cancelPost()
        #expect(f.model.posting == .idle)
        await f.model.confirmPost()
        #expect(await f.server.posts.count == 1)

        await f.model.submitDraft()
        await f.server.set(postURL, success)
        await f.model.confirmPost()
        #expect(f.model.posting == .idle)
        #expect(f.model.draft(for: a).message == "")
        #expect(await f.server.posts.count == 3)
    }

    @Test func 送信中は何も送らず書き足した文は消さない() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.hold(postURL)
        let task = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(f.model.posting == .sending)
        // 送る前に下書きが保存されている
        #expect(try StateStore(directory: f.folder).load().drafts[a.storageKey]?.message == "本文")
        await f.model.submitDraft()
        await f.model.confirmPost()
        f.model.cancelPost()
        #expect(f.model.posting == .sending)
        #expect(await f.server.posts.count == 1)

        f.write("本文と書き足し")
        await f.server.release(postURL)
        await task.value
        #expect(f.model.draft(for: a).message == "本文と書き足し")
    }

    @Test func 途中でスレを変えても送ったスレの下書きと結果だけが変わる() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("Aの本文")
        f.write("Bの本文", to: b)
        await f.server.set(postURL, failure)
        await f.server.hold(postURL)
        let task = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        await f.model.open(b, host: listHost)
        #expect(f.model.posting == .idle)
        await f.server.release(postURL)
        await task.value
        #expect(f.model.posting == .idle)
        await f.model.open(a, host: listHost)
        #expect(f.model.posting != .idle)

        await f.server.set(postURL, success)
        await f.server.hold(postURL)
        let second = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        await f.model.open(b, host: listHost)
        await f.server.release(postURL)
        await second.value
        #expect(f.model.draft(for: a).message == "" && f.model.draft(for: b).message == "Bの本文")
        #expect(f.model.posting == .idle && f.model.thread?.id == b)
    }

    @Test func 走っている取得があれば終わってから間隔を守ってもう1回だけ取る() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.set(postURL, success)
        f.now += 11
        let url = "https://egg.5ch.io/soft/dat/\(a.key).dat"
        await f.server.hold(url)
        let refresh = Task { await f.model.refresh() }
        await f.server.waitFor(url)
        let before = await f.server.datCount
        let post = Task { await f.model.submitDraft() }
        while !f.model.draft(for: a).message.isEmpty { await Task.yield() }
        #expect(f.slept.isEmpty)
        await f.server.release(url)
        await refresh.value
        await post.value
        #expect(f.slept.count == 1)
        #expect(await f.server.datCount == before + 1)
    }

    @Test func 確認画面のフォームが別のスレのものなら送り直さない() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.set(postURL, confirmPage(b))
        await f.model.submitDraft()
        await f.model.confirmPost()
        #expect(await f.server.posts.count == 1)
        #expect(f.model.posting == .failed("書き込めませんでした"))
        #expect(f.model.draft(for: a).message == "本文")
    }

    @Test func 送信中の終了は確かめ待つなら返事の後に閉じる() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var asked = 0, terminated = 0, waits = false
        delegate.askWhileSending = { asked += 1; return waits }
        delegate.terminate = { terminated += 1 }
        #expect(delegate.terminationReply(f.model) == .terminateNow)
        #expect(asked == 0)

        f.write("本文")
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.terminationReply(f.model) == .terminateNow)
        waits = true
        #expect(delegate.terminationReply(f.model) == .terminateCancel)
        #expect(asked == 2 && terminated == 0)
        await f.server.release(postURL)
        await post.value
        await delegate.waiting?.value
        #expect(terminated == 1)
    }

    @Test(arguments: [failure, "<title>?</title>", confirmPage(a)])
    func 送信中の終了を待っても書き込めなければ閉じずに内容を出す(reply: String) async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var terminated = 0, revealed: [AppModel.Unsent] = []
        delegate.askWhileSending = { true }
        delegate.terminate = { terminated += 1 }
        delegate.reveal = { revealed.append($0) }
        f.write("本文")
        await f.server.set(postURL, reply)
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.terminationReply(f.model) == .terminateCancel)
        await f.server.release(postURL)
        await post.value
        await delegate.waiting?.value
        #expect(terminated == 0 && revealed == [.post(a, host: listHost)])
    }

    @Test func 送信中の入れ替えは返事の後まで待たせる() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var installed = 0
        #expect(!delegate.postponeRelaunch(f.model) { installed += 1 })
        f.write("本文")
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(f.model) { installed += 1 })
        #expect(installed == 0)
        await f.server.release(postURL)
        await post.value
        await delegate.waiting?.value
        #expect(installed == 1)
    }

    @Test func 待たせた後に書き込めていなければ入れ替えず内容を出す() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var installed = 0, revealed: [AppModel.Unsent] = []
        delegate.reveal = { revealed.append($0) }
        f.write("本文")
        await f.server.set(postURL, failure)
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(f.model) { installed += 1 })
        await f.server.release(postURL)
        await post.value
        await settle { !revealed.isEmpty }
        #expect(installed == 0 && revealed == [.post(a, host: listHost)])
    }

    /// 待ちの処理が進むのを待つ。条件がそろっても、余計な呼び出しがないか少し見る
    private func settle(_ done: () -> Bool = { false }) async {
        for _ in 0..<200 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
        try? await Task.sleep(for: .milliseconds(50))
    }

    /// 送信中に入れ替えを頼み、返事を届ける
    private func postpone(_ f: Fixture, _ delegate: AppDelegate, reply: String, _ install: @escaping () -> Void) async {
        f.write("本文")
        await f.server.set(postURL, reply)
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(f.model, install))
        await f.server.release(postURL)
        await post.value
    }

    @Test func 確認の後に書き込めたら一度だけ入れ替える() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var installed = 0, revealed: [AppModel.Unsent] = []
        delegate.reveal = { revealed.append($0) }
        await postpone(f, delegate, reply: confirmPage(a)) { installed += 1 }
        await settle { !revealed.isEmpty }
        #expect(installed == 0 && revealed.count == 1)
        await f.server.set(postURL, success)
        await f.model.confirmPost()
        await settle { installed > 0 }
        #expect(installed == 1 && revealed.count == 1)
    }

    @Test(arguments: [confirmPage(a), failure])
    func 取りやめたら一度だけ入れ替える(reply: String) async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var installed = 0, revealed: [AppModel.Unsent] = []
        delegate.reveal = { revealed.append($0) }
        await postpone(f, delegate, reply: reply) { installed += 1 }
        await settle { !revealed.isEmpty }
        #expect(installed == 0)
        // 確認は「やめる」、失敗は欄を閉じる
        f.model.cancelPost()
        f.model.dismissPost(a)
        await settle { installed > 0 }
        #expect(installed == 1 && revealed.count == 1)
    }

    @Test func 頼み直しても二度呼ばず取り消した待ちは入れ替えない() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        let delegate = AppDelegate()
        var installed = 0, revealed = 0
        delegate.reveal = { _ in revealed += 1 }
        f.write("本文")
        await f.server.set(postURL, failure)
        await f.server.hold(postURL)
        let post = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(f.model) { installed += 1 })
        #expect(delegate.postponeRelaunch(f.model) { installed += 10 })
        await f.server.release(postURL)
        await post.value
        await settle { revealed > 0 }
        // ふだんの終了は待ちを取り消す
        #expect(delegate.terminationReply(f.model) == .terminateNow)
        f.model.dismissPost(a)
        await settle()
        #expect(installed == 0 && revealed == 1)
    }

    @Test func 書き込めなかったスレを書き込み欄を開いて出す() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write("本文")
        await f.server.set(postURL, failure)
        await f.model.submitDraft()
        await f.model.open(b, host: listHost)
        let defaults = UserDefaults(suiteName: f.suite)!
        let window = MainWindowController(model: f.model, preferences: f.preferences, defaults: defaults,
                                          searchTransport: f.server)
        defer { window.window?.contentViewController = nil }
        window.reveal(.post(a, host: listHost))
        #expect(f.model.thread?.id == a && window.posts.isComposeOpen)
        // 前に見ていたスレは残す
        #expect(f.model.tabs.map(\.id) == [a] || f.model.tabs.map(\.id) == [b, a])
    }

    @Test func 本文が空白だけなら送らない() async {
        let f = Fixture(); defer { f.clean() }
        await f.open()
        f.write(" 　\n\t")
        await f.model.submitDraft()
        #expect(f.model.posting == .idle)
        #expect(await f.server.requests.count == 1)
    }

    @Test func Cookieは共有の置き場でキャッシュは持たない() {
        let configuration = AppDelegate.sessionConfiguration()
        #expect(configuration.httpCookieStorage === HTTPCookieStorage.shared)
        #expect(configuration.urlCache == nil)
    }

    @Test func メニューに書き込むと送信がある() throws {
        let file = try #require(NSApp.mainMenu?.item(withTitle: "ファイル")?.submenu)
        let write = try #require(file.item(withTitle: "書き込む"))
        let send = try #require(file.item(withTitle: "送信"))
        #expect(write.keyEquivalent == "n" && write.keyEquivalentModifierMask == .command)
        #expect(send.keyEquivalent == "\r" && send.keyEquivalentModifierMask == .command)
    }
}

/// レスの列と書き込み欄を、画面に出さないウインドウに置く
@MainActor private final class Column {
    let f = Fixture()
    let posts: PostsViewController
    let window: NSWindow
    var sheets: [ConfirmSheet] = []
    var announced: [String] = []
    var composer: ComposeViewController { posts.composer }

    init() {
        posts = PostsViewController(model: f.model, preferences: f.preferences)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 620), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = posts
        window.setContentSize(NSSize(width: 520, height: 620))
        posts.view.layoutSubtreeIfNeeded()
        composer.present = { [weak self] _, sheet in self?.sheets.append(sheet) }
        composer.announce = { [weak self] in self?.announced.append($0) }
    }

    func open() async throws {
        await f.open()
        try await wait { self.posts.ranges.count == 1 }
        posts.openCompose()
        posts.view.layoutSubtreeIfNeeded()
    }

    func type(_ message: String) {
        composer.body.string = ""
        composer.body.insertText(message, replacementRange: NSRange(location: 0, length: 0))
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    func clean() {
        window.contentViewController = nil
        f.clean()
    }
}

@MainActor struct ComposeViewTests {
    @Test func 開くとレスの列の下に浮かびEscで閉じても下書きは残る() async throws {
        let c = Column(); defer { c.clean() }
        await c.f.open()
        try await c.wait { c.posts.ranges.count == 1 }
        #expect(!c.posts.isComposeOpen)
        let height = c.posts.scroll.frame.height
        c.posts.openCompose()
        c.posts.view.layoutSubtreeIfNeeded()
        #expect(c.posts.isComposeOpen && c.window.firstResponder === c.composer.body)
        // レスは欄の後ろを流れるので、列の高さは変わらない
        let frame = c.composer.view.frame
        #expect(frame.minX == 12 && frame.minY == 12 && frame.maxX == c.posts.view.bounds.width - 12)
        #expect(c.composer.view is NSGlassEffectView && c.posts.scroll.frame.height == height)
        #expect(!c.composer.body.isRichText && !c.composer.body.importsGraphics)
        #expect(c.composer.nameField.accessibilityLabel() == "名前")
        #expect(c.composer.mailField.accessibilityLabel() == "メール")
        #expect(c.composer.body.accessibilityLabel() == "本文")

        c.type("下書き")
        c.composer.body.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        c.posts.view.layoutSubtreeIfNeeded()
        #expect(!c.posts.isComposeOpen && c.posts.scroll.frame.height == height)
        #expect(c.f.model.draft(for: a).message == "下書き")
        c.posts.openCompose()
        #expect(c.composer.body.string == "下書き")
    }

    @Test func 確認中は返信できない() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        await c.f.server.set(postURL, confirmPage(a))
        c.type("本文")
        await c.f.model.submitDraft()
        #expect(!c.posts.canReply)
        c.posts.reply(to: 1)
        #expect(c.composer.body.string == "本文")
        c.f.model.cancelPost()
        #expect(c.posts.canReply)
    }

    @Test func 失敗した欄を閉じると待たせていた入れ替えが進む() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        let delegate = AppDelegate()
        var installed = 0, revealed = 0
        delegate.reveal = { _ in revealed += 1 }
        await c.f.server.set(postURL, failure)
        await c.f.server.hold(postURL)
        c.type("本文")
        let post = Task { await c.f.model.submitDraft() }
        await c.f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(c.f.model) { installed += 1 })
        await c.f.server.release(postURL)
        await post.value
        try await c.wait { revealed == 1 }
        #expect(installed == 0)
        c.posts.closeCompose()
        try await c.wait { installed == 1 }
    }

    /// 長いスレを開き、書き込み欄は閉じたままにする
    private func openLong(_ c: Column, count: Int = 60) async throws {
        await c.f.open()
        try await c.wait { c.posts.ranges.count == 1 }
        await c.f.server.set(datURL(a), longThread(count))
        c.f.now += 11
        await c.f.model.refresh()
        try await c.wait { c.posts.ranges.count == count }
        try await layout(c)
    }

    private func longThread(_ count: Int) -> String {
        (1...count).map { "name<><>date<> \($0)番の本文 <>題\n" }.joined()
    }

    private func layout(_ c: Column) async throws {
        for _ in 0..<3 {
            c.posts.view.layoutSubtreeIfNeeded()
            c.window.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    private func bodyHeight(_ c: Column) -> CGFloat { c.composer.body.enclosingScrollView!.frame.height }

    /// 書き込み欄の上端（本文の座標）
    private func composerTop(_ c: Column) -> CGFloat {
        c.posts.text.convert(c.composer.view.bounds, from: c.composer.view).minY
    }

    private func lines(_ count: Int) -> String { Array(repeating: "本文", count: count).joined(separator: "\n") }

    // 変換中の文字は `textDidChange` が届かない
    @Test func 案内文は変換中の1文字目で消えて消すと戻る() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("")
        let none = NSRange(location: NSNotFound, length: 0)
        #expect(!c.composer.placeholder.isHidden)
        c.composer.body.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0), replacementRange: none)
        #expect(c.composer.placeholder.isHidden && c.composer.body.hasMarkedText())
        c.composer.body.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: none)
        #expect(!c.composer.placeholder.isHidden)

        // 確定する前でも、折り返した分だけ欄が伸びる
        let one = bodyHeight(c)
        let long = String(repeating: "あ", count: 200)
        c.composer.body.setMarkedText(long, selectedRange: NSRange(location: 200, length: 0), replacementRange: none)
        try await layout(c)
        #expect(bodyHeight(c) > one + 10)
    }

    @Test func 本文は内容に合わせて8行まで伸びて消すと戻る() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        func height(_ text: String) async throws -> CGFloat {
            c.type(text)
            try await layout(c)
            return bodyHeight(c)
        }
        let one = try await height("本文")
        let three = try await height(lines(3))
        let eight = try await height(lines(8))
        let twenty = try await height(lines(20))
        #expect(one < 40, "1行 \(one)")
        #expect(three > one + 25 && eight > three + 60, "\(one) \(three) \(eight)")
        #expect(twenty == eight, "\(eight) \(twenty)")
        c.composer.body.selectAll(nil)
        c.composer.body.delete(nil)
        try await layout(c)
        #expect(bodyHeight(c) <= one, "\(bodyHeight(c))")
    }

    @Test func 末尾では最後のカードが欄の上に収まり新着に付いていっても同じ() async throws {
        let c = Column(); defer { c.clean() }
        c.posts.reducesMotion = { true }
        try await openLong(c)
        c.posts.openCompose()
        try await layout(c)
        c.posts.follow()
        try await layout(c)
        func gap(_ number: Int) -> CGFloat { composerTop(c) - (c.posts.cardRect(number)?.maxY ?? .infinity) }
        #expect(c.posts.scroll.frame.minY == 0)
        #expect(gap(60) >= 0 && gap(60) < 30, "\(gap(60))")
        c.type(lines(5))
        try await layout(c)
        #expect(gap(60) >= 0 && gap(60) < 30, "伸びた後 \(gap(60))")
        c.type("")
        try await layout(c)
        #expect(gap(60) >= 0 && gap(60) < 30, "縮んだ後 \(gap(60))")
        await c.f.server.set(datURL(a), longThread(63))
        c.f.now += 11
        await c.f.model.refresh()
        try await c.wait { c.posts.ranges.count == 63 }
        try await layout(c)
        #expect(gap(63) >= 0 && gap(63) < 30, "新着 \(gap(63))")
        c.posts.closeCompose()
        try await layout(c)
        let blank = c.posts.scroll.contentView.bounds.maxY - c.posts.cardRect(63)!.maxY
        #expect(abs(blank - 22) <= 1, "閉じた後 \(blank)")
    }

    @Test func 途中を読んでいるときは開閉と伸び縮みで位置が変わらない() async throws {
        let c = Column(); defer { c.clean() }
        try await openLong(c)
        c.posts.select(post: 30)
        try await layout(c)
        func place() -> CGFloat { c.posts.top(of: 30)! - c.posts.scroll.contentView.bounds.minY }
        let start = place()
        c.posts.openCompose()
        try await layout(c)
        #expect(abs(place() - start) < 1, "開く")
        c.type(lines(8))
        try await layout(c)
        #expect(abs(place() - start) < 1, "伸びる")
        c.type("")
        try await layout(c)
        #expect(abs(place() - start) < 1, "縮む")
        c.posts.closeCompose()
        try await layout(c)
        #expect(abs(place() - start) < 1, "閉じる")
    }

    @Test func 状況の文は出るときだけ場所を取る() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("本文")
        try await layout(c)
        let height = c.composer.view.frame.height
        #expect(c.composer.statusScroll.isHidden && height < 90, "\(height)")
        await c.f.server.set(postURL, failure)
        c.composer.submit()
        try await c.wait { !c.composer.statusScroll.isHidden && c.composer.status.string.hasPrefix("ＥＲＲＯＲ") }
        try await layout(c)
        // 理由の2行がすべて見える
        #expect(c.composer.statusScroll.frame.height >= 30, "\(c.composer.statusScroll.frame.height)")
        #expect(c.composer.view.frame.height >= height + 30)
        c.type("書き直し")
        #expect(c.composer.sendButton.isEnabled)
        #expect(c.composer.sendButton.accessibilityLabel() == "送信")
    }

    @Test func 欄の後ろに隠れたレスは既読にしない() async throws {
        let c = Column(); defer { c.clean() }
        c.posts.readWait = {}
        try await openLong(c)
        c.posts.openCompose()
        try await layout(c)
        c.posts.select(post: 30)
        try await layout(c)
        // 30番の見出しを、欄の上端のすぐ下に置く
        let clip = c.posts.scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: c.posts.top(of: 30)! - (composerTop(c) - clip.bounds.minY) - 4))
        c.posts.scroll.reflectScrolledClipView(clip)
        try await layout(c)
        #expect(c.posts.top(of: 30)! > composerTop(c) && c.posts.top(of: 30)! < clip.bounds.maxY)
        #expect(c.posts.lastVisiblePost() == 29)
    }

    @Test func 下書きはスレごとに入れ替わる() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("Aの本文")
        c.composer.nameField.stringValue = "名"
        c.composer.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: c.composer.nameField))
        await c.f.model.open(b, host: listHost)
        try await c.wait { c.composer.body.string.isEmpty && c.composer.nameField.stringValue.isEmpty }
        await c.f.model.open(a, host: listHost)
        try await c.wait { c.composer.body.string == "Aの本文" && c.composer.nameField.stringValue == "名" }
    }

    @Test func 変換中と空白だけのときは送らない() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        #expect(!c.composer.canSend)
        try await c.wait { !c.composer.sendButton.isEnabled }
        #expect(c.composer.sendButton.accessibilityHelp() == "本文を入力してください")

        c.composer.body.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0),
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(c.composer.body.hasMarkedText() && !c.composer.canSend)
        c.composer.submit()
        #expect(c.f.model.posting == .idle)
        c.composer.body.unmarkText()
        #expect(c.composer.canSend)
    }

    @Test func 送ると入力欄の内容が下書きになり成功で本文が消える() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        // 通知が来ていない入力も、送る直前に下書きへ書く
        c.composer.body.string = "本文"
        await c.f.server.hold(postURL)
        c.composer.submit()
        #expect(c.f.model.posting == .sending && c.f.model.draft(for: a).message == "本文")
        c.composer.submit()
        await c.f.server.waitFor(postURL)
        try await c.wait { !c.composer.sendButton.isEnabled && c.composer.status.string == "送信中…" }
        await c.f.server.release(postURL)
        try await c.wait { c.composer.body.string.isEmpty && c.composer.statusScroll.isHidden }
        #expect(await c.f.server.posts.count == 1)
        #expect(c.announced == ["送信中…", "書き込みました"])
    }

    @Test func 名前を変換している間に成功しても送った本文は欄に残らない() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("本文")
        await c.f.server.hold(postURL)
        c.composer.submit()
        await c.f.server.waitFor(postURL)
        c.window.makeFirstResponder(c.composer.nameField)
        let editor = try #require(c.composer.nameField.currentEditor() as? NSTextView)
        editor.setMarkedText("なまえ", selectedRange: NSRange(location: 3, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(editor.hasMarkedText())
        await c.f.server.release(postURL)
        try await c.wait { c.composer.body.string.isEmpty }
        #expect(editor.hasMarkedText())
    }

    @Test func 失敗の理由と不明は文字のまま出して送ったスレだけに見せる() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        await c.f.server.set(postURL, failure)
        c.type("本文")
        c.composer.submit()
        let reason = "ＥＲＲＯＲ：本文が長すぎます！\n<b>"
        try await c.wait { c.composer.status.string == reason && !c.composer.statusScroll.isHidden }
        #expect(c.composer.status.isSelectable && !c.composer.status.isEditable && !c.composer.status.isRichText)
        #expect(c.composer.status.accessibilityLabel() == "送信できなかった理由")
        #expect(c.announced.last == reason)

        await c.f.model.open(b, host: listHost)
        try await c.wait { c.composer.statusScroll.isHidden }
        await c.f.model.open(a, host: listHost)
        try await c.wait { c.composer.status.string == reason }

        await c.f.server.set(postURL, "<title>?</title>")
        c.composer.submit()
        try await c.wait { c.composer.status.string == "書き込めたか分かりません。スレを更新して確かめてください。" }
    }

    @Test func 本文を入れ替えたら取り消しの履歴を消し打っただけでは消さない() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.composer.focus()
        c.composer.body.insertText("返信の文", replacementRange: c.composer.body.selectedRange())
        try await c.wait { c.f.model.draft(for: a).message == "返信の文" }
        let undo = try #require(c.composer.body.undoManager)
        #expect(undo.canUndo)
        // 書き込みの成功と同じく、下書きを外から空にする
        c.f.write("")
        try await c.wait { c.composer.body.string.isEmpty }
        #expect(!undo.canUndo)
    }

    @Test func 過去ログのスレには送れず理由を出す() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("本文")
        await c.f.server.setStatus(datURL(a), 404)
        c.f.now += 11
        await c.f.model.refresh()
        try await c.wait { c.composer.status.string == "このスレは過去ログになったため、書き込めません" }
        try await c.wait { c.posts.threadTitle.stringValue.hasSuffix("［過去ログ］") }
        #expect(!c.composer.canSend && !c.composer.sendButton.isEnabled)
        #expect(c.composer.sendButton.accessibilityHelp() == "このスレは過去ログになったため、書き込めません")
        await c.f.model.submitDraft()
        #expect(await c.f.server.posts.isEmpty)
    }

    @Test func 確認画面は送ったスレだけに出しReturnとEscはやめる() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        await c.f.server.set(postURL, confirmPage(a))
        c.type("本文")
        await c.f.server.hold(postURL)
        c.composer.submit()
        await c.f.server.waitFor(postURL)
        await c.f.model.open(b, host: listHost)
        await c.f.server.release(postURL)
        try await Task.sleep(for: .milliseconds(100))
        #expect(c.sheets.isEmpty)

        await c.f.model.open(a, host: listHost)
        try await c.wait { c.sheets.count == 1 }
        let sheet = c.sheets[0]
        #expect(sheet.text.string.hasPrefix("投稿確認\n全文を読んでください"))
        #expect(sheet.cancelButton.title == "やめる" && sheet.agreeButton.title == "同意して書き込む")
        #expect(sheet.agreeButton.keyEquivalent.isEmpty && sheet.initialFirstResponder === sheet.cancelButton)

        // 別のスレに移ると閉じ、状態は残る
        await c.f.model.open(b, host: listHost)
        try await c.wait { c.composer.sheet == nil }
        await c.f.model.open(a, host: listHost)
        try await c.wait { c.sheets.count == 2 }

        #expect(c.sheets[1].performKeyEquivalent(with: try key("\r", 36, c.sheets[1])))
        #expect(c.f.model.posting == .idle && c.composer.sheet == nil)

        c.composer.submit()
        try await c.wait { c.sheets.count == 3 }
        c.sheets[2].makeFirstResponder(c.sheets[2].text)
        c.sheets[2].sendEvent(try key("\u{1b}", 53, c.sheets[2]))
        #expect(c.f.model.posting == .idle && c.composer.sheet == nil)
        #expect(await c.f.server.posts.count == 2)

        c.composer.submit()
        try await c.wait { c.sheets.count == 4 }
        await c.f.server.set(postURL, success)
        c.sheets[3].agreeButton.performClick(nil)
        try await c.wait { c.f.model.posting == .idle && c.composer.body.string.isEmpty }
        #expect(await c.f.server.posts.count == 4)
    }

    private func key(_ characters: String, _ code: UInt16, _ window: NSWindow) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                      windowNumber: window.windowNumber, context: nil, characters: characters,
                                      charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
    }
}

@MainActor struct OwnPostTests {
    private func thread(_ bodies: [String]) -> String {
        bodies.map { "name<><>date<> \($0) <>題\n" }.joined()
    }

    /// 1 レスのスレを開き、送った後に `after` が足されるようにする
    private func fixture(adding after: [String] = [], message: String = "本文") async -> Fixture {
        let f = Fixture()
        await f.open()
        f.write(message)
        await f.server.set(datURL(a), thread(["1"] + after))
        f.now += 11
        return f
    }

    private func refresh(_ f: Fixture, _ bodies: [String]) async {
        await f.server.set(datURL(a), thread(bodies))
        f.now += 11
        await f.model.refresh()
    }

    private func saved(_ f: Fixture) throws -> Set<Int>? {
        try StateStore(directory: f.folder).load().threads[a.storageKey]?.mine
    }

    @Test func 応答の番号を印にしてすぐ保存する() async throws {
        // 同じ文の他人のレスがあっても、番号のほうを使う
        let f = await fixture(adding: ["本文", "本文"]); defer { f.clean() }
        await f.server.setHeaders(postURL, ["X-Resnum": "3"])
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [3])
        #expect(try saved(f) == [3])
    }

    @Test func レスが届く前でも番号を保存し更新しても消さない() async throws {
        let f = await fixture(); defer { f.clean() }
        await f.server.setHeaders(postURL, ["X-Resnum": "9"])
        await f.model.submitDraft()
        #expect(try saved(f) == [9])
        await refresh(f, ["1", "2", "3"])
        f.model.flush()
        #expect(f.model.ownPosts == [9])
        #expect(try saved(f) == [9])
    }

    @Test(arguments: ["1", "0", "x"]) func 使えない番号なら本文で探す(header: String) async throws {
        let f = await fixture(adding: ["本文"]); defer { f.clean() }
        await f.server.setHeaders(postURL, ["X-Resnum": header])
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [2])
    }

    @Test func 番号がなければ送る前より後の一致が1つのときだけ付ける() async throws {
        // 送る前からある同じ本文（1番）は候補にしない
        let f = Fixture(); defer { f.clean() }
        await f.open()
        await refresh(f, ["本文"])
        f.write("本文")
        await f.server.set(datURL(a), thread(["本文", "他", "本 文"]))
        f.now += 11
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [3])
        #expect(try saved(f) == [3])
    }

    @Test func 一致が2つなら付けずに探すのもやめる() async {
        let f = await fixture(adding: ["本文", "本文"]); defer { f.clean() }
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [])
        await refresh(f, ["1", "本文"])
        #expect(f.model.ownPosts == [])
    }

    @Test func 送った後の取得でも見つからなければ探すのをやめる() async {
        let f = await fixture(adding: ["他"]); defer { f.clean() }
        await f.model.submitDraft()
        await refresh(f, ["1", "他", "本文"])
        #expect(f.model.ownPosts == [])
    }

    @Test func CP932にない字も戻した後の字で比べる() async {
        let f = await fixture(adding: ["絵文字&#128512;"], message: "絵文字😀"); defer { f.clean() }
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [2])
    }

    @Test func 分からないときは同じ本文が届いても付けない() async throws {
        let f = await fixture(); defer { f.clean() }
        await f.server.set(postURL, "<title>?</title>")
        await f.model.submitDraft()
        #expect(f.model.posting == .unknown)
        await refresh(f, ["1", "本文"])
        #expect(f.model.ownPosts == [])
    }

    @Test func 失敗とやめるでは探さない() async {
        let f = await fixture(); defer { f.clean() }
        await f.server.set(postURL, failure)
        await f.model.submitDraft()
        await refresh(f, ["1", "本文"])
        #expect(f.model.ownPosts == [])

        await f.server.set(postURL, confirmPage(a))
        await f.model.submitDraft()
        f.model.cancelPost()
        await refresh(f, ["1", "本文", "本文"])
        #expect(f.model.ownPosts == [])
    }

    @Test func 確認画面を経ても送る直前の番号から探す() async {
        let f = await fixture(); defer { f.clean() }
        await f.server.set(postURL, confirmPage(a))
        await f.model.submitDraft()
        // 確認を読んでいる間に届いた同じ本文は、他人のもの
        await refresh(f, ["1", "本文"])
        await f.server.set(postURL, success)
        await f.server.set(datURL(a), thread(["1", "本文", "本文"]))
        f.now += 11
        await f.model.confirmPost()
        #expect(f.model.ownPosts == [3])
    }

    @Test func 送信中に始まった取得では付けず次の取得で付ける() async {
        let f = await fixture(adding: ["本文"]); defer { f.clean() }
        await f.server.hold(datURL(a))
        let load = Task { await f.model.refresh() }
        await f.server.waitFor(datURL(a))
        // 送った後の取得は、走っている取得が終わってから始まる
        let post = Task { await f.model.submitDraft() }
        while !f.model.draft(for: a).message.isEmpty { await Task.yield() }
        f.whileSleeping = {
            #expect(f.model.ownPosts == [])
            // 他人のレスは消され、自分のレスが届く
            await f.server.set(datURL(a), self.thread(["1", "あぼーん", "本文"]))
        }
        await f.server.release(datURL(a))
        await load.value
        await post.value
        #expect(f.model.ownPosts == [3])
    }

    @Test func 取得に失敗したら次の取得まで持ち越す() async {
        let f = await fixture(adding: ["本文"]); defer { f.clean() }
        await f.server.setStatus(datURL(a), 500)
        await f.model.submitDraft()
        #expect(f.model.ownPosts == [])
        await f.server.setStatus(datURL(a), 200)
        f.now += 600
        await f.model.refresh()
        #expect(f.model.ownPosts == [2])
    }

    @Test func 送信中の取得で届いていれば変化なしの応答でも見つける() async {
        let f = await fixture(adding: ["本文"]); defer { f.clean() }
        await f.server.hold(postURL)
        let task = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        await f.model.refresh()
        await f.server.setStatus(datURL(a), 304)
        await f.server.release(postURL)
        await task.value
        #expect(f.model.ownPosts == [2])
    }

    @Test func 別のスレへ移っても番号を別のスレに付けない() async throws {
        let f = await fixture(); defer { f.clean() }
        await f.server.setHeaders(postURL, ["X-Resnum": "2"])
        await f.server.hold(postURL)
        let task = Task { await f.model.submitDraft() }
        await f.server.waitFor(postURL)
        await f.model.open(b, host: listHost)
        await f.server.release(postURL)
        await task.value
        #expect(f.model.ownPosts == [])
        #expect(try StateStore(directory: f.folder).load().threads[b.storageKey]?.mine == nil)
        #expect(try saved(f) == [2])
    }

    @Test func 開き直しても残る() async {
        let f = await fixture(adding: ["本文"]); defer { f.clean() }
        await f.model.submitDraft()
        f.model.flush()
        let next = AppModel(directory: f.folder, transport: f.server, preferences: f.preferences, version: "0.1.0",
                            now: { f.now })
        await next.open(a, host: listHost)
        #expect(next.ownPosts == [2])
    }
}

// MARK: - スレ立て

private let board = Board(name: "板", host: listHost, directory: "soft")
private let other = Board(name: "別の板", host: listHost, directory: "news")
private let boardURL = "https://egg.5ch.io/soft/"
private let subjectURL = "https://egg.5ch.io/soft/subject.txt"
private let made = ThreadID(board: "soft", key: "1800000005")!
private let createForm = """
<form method="POST" action="/test/bbs.cgi"><input name="subject"><input type="hidden" name="bbs" value="soft">
<input type="hidden" name="time" value="1"><input type="submit" name="submit" value="新規スレッド作成"></form>
"""
private let createConfirm = """
<title>■ 書き込み確認 ■</title><body>投稿確認<form method="POST" action="../test/bbs.cgi">
<input type="hidden" name="subject" value="新しい題"><input type="hidden" name="bbs" value="soft">
<input type="submit" name="submit" value="新規スレッド作成"></form></body>
"""
private let notFound = "スレを立てました。一覧から開いてください"

private func subjects(_ rows: [(String, String)]) -> String {
    rows.map { "\($0.0).dat<>\($0.1) (1)\n" }.joined()
}

/// 板を選び、下書きを書いて、立てたスレが読めるようにする
@MainActor private func creationFixture(place: String? = "soft/1800000005", first: String = "本文") async -> Fixture {
    let f = Fixture()
    await f.server.set(boardURL, createForm)
    await f.server.set(postURL, success)
    if let place { await f.server.setHeaders(postURL, ["X-PostPlace": place]) }
    await f.server.set(subjectURL, subjects([("1700000001", "新しい題")]))
    await f.server.set("https://egg.5ch.io/news/subject.txt", subjects([("1700000009", "別")]))
    await f.server.set(datURL(made), "name<><>date<> \(first) <>新しい題\n")
    await f.model.select(.board(board))
    f.model.setThreadDraft(ThreadDraft(subject: "新しい題", name: "名", mail: "sage", message: "本文"), for: board)
    f.now += 11
    return f
}

extension Server {
    var listCount: Int { requests.count { $0.url!.absoluteString == subjectURL } }
}

@MainActor struct ThreadCreationTests {
    private let left = ThreadDraft(subject: "", name: "名", mail: "sage", message: "")

    @Test func X_PostPlaceのスレを開き1に印を付け題名と本文だけを消す() async throws {
        let f = await creationFixture(); defer { f.clean() }
        await f.model.createThread(on: board)
        #expect(f.model.creation(for: board) == .idle && f.model.thread?.id == made)
        #expect(f.model.ownPosts == [1])
        #expect(f.model.threadDraft(for: board) == left)
        #expect(await f.server.posts.count == 1)
        #expect(await f.server.listCount == 1)
        #expect(try StateStore(directory: f.folder).load().threads[made.storageKey]?.mine == [1])
    }

    @Test func 本文が違えば印を付けない() async {
        let f = await creationFixture(first: "他の本文"); defer { f.clean() }
        await f.model.createThread(on: board)
        #expect(f.model.thread?.id == made && f.model.ownPosts == [])
    }

    @Test func 別の板へ移っていたら開かない() async {
        let f = await creationFixture(); defer { f.clean() }
        await f.server.hold(postURL)
        let task = Task { await f.model.createThread(on: board) }
        await f.server.waitFor(postURL)
        await f.model.select(.board(other))
        #expect(f.model.creation(for: other) == .idle && f.model.creation(for: board) == .sending)
        await f.server.release(postURL)
        await task.value
        #expect(f.model.thread == nil && f.model.selection == .board(other))
        #expect(f.model.notice == "板に\(notFound)")
    }

    @Test(arguments: [nil, "news/1800000005", "soft/x"]) func 場所が分からなければ一覧を1回更新して開く(place: String?) async {
        let f = await creationFixture(place: place); defer { f.clean() }
        // 前からある同じ題名、送る前に立った他人の同じ題名、別の題名は選ばない
        await f.server.set(subjectURL, subjects([("1700000001", "新しい題"), ("1799999000", "新しい題"),
                                                 ("1800000006", "違う"), ("1800000005", "新しい 題")]))
        await f.model.createThread(on: board)
        #expect(f.model.thread?.id == made && f.model.ownPosts == [1])
        #expect(await f.server.listCount == 2)
    }

    @Test(arguments: [[("1800000005", "新しい題"), ("1800000006", "新しい題")], [("1800000006", "違う")]])
    func 一つに決まらなければ開かずに知らせる(rows: [(String, String)]) async {
        let f = await creationFixture(place: nil); defer { f.clean() }
        await f.server.set(subjectURL, subjects(rows))
        await f.model.createThread(on: board)
        #expect(f.model.thread == nil && f.model.notice == notFound)
        #expect(f.model.threadDraft(for: board) == left)
        #expect(await f.server.listCount == 2)
    }

    @Test func 一覧の自動更新が走っていたら終わるのを待って探す() async {
        let f = await creationFixture(place: nil); defer { f.clean() }
        await f.server.hold(subjectURL)
        let auto = Task { await f.model.autoRefreshList() }
        await f.server.waitFor(subjectURL)
        let task = Task { await f.model.createThread(on: board) }
        for _ in 0..<500 where await f.server.posts.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        try? await Task.sleep(for: .milliseconds(50))
        await f.server.set(subjectURL, subjects([("1800000005", "新しい題")]))
        f.now += 11
        await f.server.release(subjectURL)
        _ = await auto.value
        await task.value
        #expect(f.model.thread?.id == made)
    }

    @Test func 一覧の更新は10秒の間隔を守る() async {
        let f = await creationFixture(place: nil); defer { f.clean() }
        f.now -= 8
        await f.model.createThread(on: board)
        #expect(f.slept.count == 1 && f.slept[0] >= .seconds(7) && f.slept[0] < .seconds(8))
        #expect(await f.server.listCount == 2)
    }

    @Test func 送信中の終了を待ってもスレを立てられなければ閉じない() async {
        let f = await creationFixture(); defer { f.clean() }
        let delegate = AppDelegate()
        var terminated = 0, revealed: [AppModel.Unsent] = []
        delegate.askWhileSending = { true }
        delegate.terminate = { terminated += 1 }
        delegate.reveal = { revealed.append($0) }
        await f.server.set(postURL, failure)
        await f.server.hold(postURL)
        let task = Task { await f.model.createThread(on: board) }
        await f.server.waitFor(postURL)
        #expect(delegate.terminationReply(f.model) == .terminateCancel)
        await f.server.release(postURL)
        await task.value
        await delegate.waiting?.value
        #expect(terminated == 0 && revealed == [.thread])
    }

    @Test func 失敗と不明では下書きが残り自動で送り直さない() async {
        let f = await creationFixture(); defer { f.clean() }
        let draft = f.model.threadDraft(for: board)
        await f.server.set(postURL, failure)
        await f.model.createThread(on: board)
        #expect(f.model.creation(for: board) == .failed("ＥＲＲＯＲ：本文が長すぎます！\n<b>"))
        await f.server.set(postURL, "<title>?</title>")
        await f.model.createThread(on: board)
        #expect(f.model.creation(for: board) == .unknown)
        #expect(f.model.threadDraft(for: board) == draft && f.model.thread == nil)
        #expect(await f.server.posts.count == 2)
    }

    @Test func 送る前の失敗は送らず理由を出す() async {
        let f = await creationFixture(); defer { f.clean() }
        await f.server.set(boardURL, form(a))
        await f.model.createThread(on: board)
        #expect(f.model.creation(for: board) == .failed("スレ立てのフォームが見つかりません"))
        #expect(await f.server.posts.isEmpty)
    }

    @Test(arguments: [("", "本文"), (" 　\n", "本文"), ("題", ""), ("題", " \n")])
    func 題名か本文が空白だけなら送らない(subject: String, message: String) async {
        let f = await creationFixture(); defer { f.clean() }
        f.model.setThreadDraft(ThreadDraft(subject: subject, name: "", mail: "", message: message), for: board)
        await f.model.createThread(on: board)
        #expect(f.model.creation(for: board) == .idle)
        #expect(await f.server.requests.count == 1)
    }

    @Test func 送信中と確認の間は送り直さず下書きは保存してある() async throws {
        let f = await creationFixture(); defer { f.clean() }
        await f.server.set(postURL, createConfirm)
        await f.server.hold(postURL)
        let task = Task { await f.model.createThread(on: board) }
        await f.server.waitFor(postURL)
        #expect(try StateStore(directory: f.folder).load().threadDrafts["soft"]?.subject == "新しい題")
        await f.model.createThread(on: board)
        await f.model.confirmThread(on: board)
        f.model.cancelThread(on: board)
        #expect(f.model.creation(for: board) == .sending)
        await f.server.release(postURL)
        await task.value
        guard case .confirm = f.model.creation(for: board) else { Issue.record("確認にならない"); return }
        await f.model.createThread(on: board)
        #expect(await f.server.posts.count == 1)

        f.model.cancelThread(on: board)
        #expect(f.model.creation(for: board) == .idle)
        await f.model.confirmThread(on: board)
        #expect(await f.server.posts.count == 1)

        await f.model.createThread(on: board)
        await f.server.set(postURL, success)
        await f.model.confirmThread(on: board)
        #expect(f.model.thread?.id == made && f.model.ownPosts == [1])
        #expect(await f.server.posts.count == 3)
    }
}

@MainActor struct NewThreadSheetTests {
    @MainActor private final class Panel {
        let f: Fixture
        let sheet: NewThreadSheet
        var confirms: [ConfirmSheet] = []
        var announced: [String] = []
        var opened: [URL] = []
        var closed = 0

        init(_ f: Fixture) {
            self.f = f
            sheet = NewThreadSheet(model: f.model, board: board)
            sheet.present = { [weak self] _, confirm in self?.confirms.append(confirm) }
            sheet.announce = { [weak self] in self?.announced.append($0) }
            sheet.openURL = { [weak self] in self?.opened.append($0) }
            sheet.onClose = { [weak self] in self?.closed += 1 }
        }

        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
            #expect(condition())
        }

        func key(_ characters: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                          windowNumber: sheet.windowNumber, context: nil, characters: characters,
                                          charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        }
    }

    @Test func 立てられなかったシートを閉じると待たせていた入れ替えが進む() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        let delegate = AppDelegate()
        var installed = 0, revealed = 0
        delegate.reveal = { _ in revealed += 1 }
        await p.f.server.set(postURL, failure)
        await p.f.server.hold(postURL)
        let task = Task { await p.f.model.createThread(on: board) }
        await p.f.server.waitFor(postURL)
        #expect(delegate.postponeRelaunch(p.f.model) { installed += 1 })
        await p.f.server.release(postURL)
        await task.value
        try await p.wait { revealed == 1 && p.sheet.closeButton.isEnabled }
        #expect(installed == 0)
        p.sheet.closeButton.performClick(nil)
        try await p.wait { installed == 1 }
    }

    @Test func 板の名前と下書きを出しEscで閉じても下書きは残る() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        #expect(p.sheet.heading.stringValue == "板")
        #expect(p.sheet.subjectField.stringValue == "新しい題" && p.sheet.body.string == "本文")
        #expect(p.sheet.nameField.stringValue == "名" && p.sheet.mailField.stringValue == "sage")
        #expect(!p.sheet.body.isRichText && !p.sheet.body.importsGraphics)
        #expect(p.sheet.subjectField.accessibilityLabel() == "題名" && p.sheet.body.accessibilityLabel() == "本文")
        p.sheet.rulesButton.performClick(nil)
        #expect(p.opened.map(\.absoluteString) == [boardURL])

        p.sheet.subjectField.stringValue = "書き直した題"
        p.sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: p.sheet.subjectField))
        p.sheet.makeFirstResponder(p.sheet.body)
        p.sheet.body.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        #expect(p.closed == 1 && p.f.model.threadDraft(for: board).subject == "書き直した題")
    }

    @Test func Returnでは送らず変換中と空白だけのときも送らない() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        p.sheet.makeFirstResponder(p.sheet.subjectField)
        _ = p.sheet.performKeyEquivalent(with: try p.key("\r", 36))
        #expect(p.f.model.creation(for: board) == .idle)

        p.sheet.makeFirstResponder(p.sheet.body)
        p.sheet.body.setMarkedText("にほん", selectedRange: NSRange(location: 3, length: 0),
                                   replacementRange: NSRange(location: NSNotFound, length: 0))
        _ = p.sheet.performKeyEquivalent(with: try p.key("\r", 36, .command))
        #expect(!p.sheet.canSend && p.f.model.creation(for: board) == .idle)
        p.sheet.body.unmarkText()

        p.sheet.subjectField.stringValue = " "
        p.sheet.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: p.sheet.subjectField))
        #expect(!p.sheet.sendButton.isEnabled && p.sheet.sendButton.accessibilityHelp() == "題名を入力してください")
        #expect(await p.f.server.posts.isEmpty)
    }

    @Test func コマンドReturnで送り送信中は閉じられず成功で閉じる() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        await p.f.server.hold(postURL)
        #expect(p.sheet.performKeyEquivalent(with: try p.key("\r", 36, .command)))
        await p.f.server.waitFor(postURL)
        #expect(!p.sheet.sendButton.isEnabled && !p.sheet.closeButton.isEnabled)
        #expect(!p.sheet.subjectField.isEditable && !p.sheet.body.isEditable)
        #expect(p.sheet.status.string == "送信中…")
        p.sheet.cancelOperation(nil)
        p.sheet.submit()
        #expect(p.closed == 0)
        await p.f.server.release(postURL)
        try await p.wait { p.closed == 1 }
        #expect(await p.f.server.posts.count == 1)
        #expect(p.announced == ["送信中…", "スレを立てました"])
    }

    @Test func 失敗と不明はシートに出して閉じない() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        await p.f.server.set(postURL, failure)
        p.sheet.submit()
        let reason = "ＥＲＲＯＲ：本文が長すぎます！\n<b>"
        try await p.wait { p.sheet.status.string == reason }
        #expect(p.sheet.status.isSelectable && !p.sheet.status.isEditable && p.sheet.body.isEditable)
        await p.f.server.set(postURL, "<title>?</title>")
        p.sheet.submit()
        try await p.wait { p.sheet.status.string == "スレを立てられたか分かりません。一覧を更新して確かめてください。" }
        #expect(p.closed == 0)
    }

    @Test func 確認はやめるが既定で同意したときだけ立てる() async throws {
        let p = Panel(await creationFixture()); defer { p.f.clean() }
        await p.f.server.set(postURL, createConfirm)
        p.sheet.submit()
        try await p.wait { p.confirms.count == 1 }
        #expect(p.confirms[0].agreeButton.title == "同意してスレを立てる" && p.confirms[0].cancelButton.title == "やめる")
        p.confirms[0].cancelButton.performClick(nil)
        #expect(p.f.model.creation(for: board) == .idle && p.closed == 0)

        p.sheet.submit()
        try await p.wait { p.confirms.count == 2 }
        await p.f.server.set(postURL, success)
        p.confirms[1].agreeButton.performClick(nil)
        try await p.wait { p.closed == 1 }
        #expect(await p.f.server.posts.count == 3)
    }
}
