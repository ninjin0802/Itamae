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
    private var missing: Set<String> = []

    var posts: [URLRequest] { requests.filter { $0.httpMethod == "POST" } }
    var datCount: Int { requests.count { $0.url!.path.hasSuffix(".dat") } }

    func set(_ url: String, _ body: String) { bodies[url] = body }
    func set404(_ url: String) { missing.insert(url) }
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
        let response = HTTPURLResponse(url: request.url!, statusCode: missing.contains(url) ? 404 : 200, httpVersion: nil, headerFields: [:])!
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
    @Test func 開くとレスの列の下に出てEscで閉じても下書きは残る() async throws {
        let c = Column(); defer { c.clean() }
        await c.f.open()
        try await c.wait { c.posts.ranges.count == 1 }
        #expect(!c.posts.isComposeOpen)
        let height = c.posts.scroll.frame.height
        c.posts.openCompose()
        c.posts.view.layoutSubtreeIfNeeded()
        #expect(c.posts.isComposeOpen && c.window.firstResponder === c.composer.body)
        #expect(c.posts.scroll.frame.minY >= c.composer.view.frame.maxY && c.posts.scroll.frame.height < height)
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

    @Test func 過去ログのスレには送れず理由を出す() async throws {
        let c = Column(); defer { c.clean() }
        try await c.open()
        c.type("本文")
        await c.f.server.set404(datURL(a))
        c.f.now += 11
        await c.f.model.refresh()
        try await c.wait { c.composer.status.string == "このスレは過去ログになったため、書き込めません" }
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
