import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private actor HeldTransport: HTTPTransport {
    private var release: CheckedContinuation<Void, Never>?
    private(set) var isHolding = false

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        await withCheckedContinuation {
            release = $0
            isHolding = true
        }
        let body = "<br><b>雑談</b><br>\n<A HREF=https://egg.5ch.io/software/>ソフト</A><br>"
        return (body.data(using: .shiftJIS)!,
                HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }

    func go() { release?.resume() }
}

// 本物の保存データと同じ場所で動くので、消すのは一時フォルダと別名の領域だけ
@MainActor private final class Fixture {
    let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    var root: URL { base.appending(path: "Data", directoryHint: .isDirectory) }
    let suite = "ItamaeTests.\(UUID().uuidString)"
    lazy var defaults = UserDefaults(suiteName: suite)!
    let cookies = URLSessionConfiguration.ephemeral.httpCookieStorage!
    lazy var cache = URLCache(memoryCapacity: 0, diskCapacity: 1_000_000, directory: base.appending(path: "urlcache"))
    var sending = false, updating = false, elsewhere = false, answer = true
    var events: [String] = [], messages: [String] = []
    var stop: () -> Void = {}
    var whileNotifying: () -> Void = {}

    static let files = [
        "Library/Application Support/Itamae/state.json", "Library/Application Support/Itamae/logs/soft/1.dat",
        "Library/Caches/media/Cache.db", "Library/Caches/other", "tmp/part", "Library/WebKit/a/b",
        "Library/HTTPStorages/x", "Library/Cookies/Cookies.binarycookies", "Library/Saved Application State/s/w",
    ]

    init() throws {
        for path in Self.files { try write("Data/" + path) }
        try write("outside")
        try write("Data/Library/Application Support/Other/keep")
        defaults.set("dark", forKey: "appearance")
        cookies.setCookie(HTTPCookie(properties: [.name: "a", .value: "b", .domain: ".5ch.io", .path: "/"])!)
    }

    func write(_ path: String) throws {
        let file = base.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("0123456789".utf8).write(to: file)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: base.appending(path: path).path) }

    var untouched: Bool {
        Self.files.allSatisfy { exists("Data/" + $0) } && defaults.string(forKey: "appearance") == "dark"
            && cookies.cookies?.count == 1
    }

    func run() {
        Uninstaller(root: root, defaults: defaults, domain: suite, cookies: cookies, cache: cache,
                    removeNotifications: { self.events.append("notifications") },
                    isSending: { self.sending }, isUpdating: { self.updating }, isRunningElsewhere: { self.elsewhere },
                    confirm: { self.messages.append($0); return self.answer },
                    notify: { self.messages.append("\($0)\n\($1)"); self.whileNotifying() },
                    stop: { self.events.append("stop"); self.stop() },
                    reveal: { self.events.append("reveal") },
                    terminate: { self.events.append("terminate") }).run()
    }

    func clean() {
        try? FileManager.default.removeItem(at: base)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor struct UninstallerTests {
    @Test func 渡した場所の中だけを消して場所を開き終了する() throws {
        let f = try Fixture(); defer { f.clean() }
        f.run()
        #expect(Fixture.files.allSatisfy { !f.exists("Data/" + $0) })
        #expect(f.exists("outside") && f.exists("Data/Library/Application Support/Other/keep"))
        #expect(f.defaults.string(forKey: "appearance") == nil && f.cookies.cookies?.isEmpty == true)
        #expect(f.events == ["stop", "notifications", "reveal", "terminate"])
        // 9個のファイルで 90 バイト
        #expect(f.messages.count == 1 && f.messages[0].contains("90") && f.messages[0].contains("元に戻せません"))
    }

    @Test func キャンセルと送信中ともう1つ動いている間は何も変わらない() throws {
        for set in [{ (f: Fixture) in f.answer = false }, { $0.sending = true }, { $0.elsewhere = true }] {
            let f = try Fixture(); defer { f.clean() }
            set(f)
            f.run()
            #expect(f.untouched && f.events.isEmpty && f.messages.count == 1)
        }
    }

    @Test func 消せないものがあれば知らせてから終了し設定は最後に消す() throws {
        let f = try Fixture()
        // 知らせを出している間に書かれた設定も残さない
        f.whileNotifying = { f.events.append("notify"); f.defaults.set("2026", forKey: "SULastCheckTime") }
        let locked = f.root.appending(path: "Library/WebKit/a")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
            f.clean()
        }
        f.run()
        #expect(f.events == ["stop", "notifications", "notify", "terminate"])
        #expect(f.messages.last?.contains("Library/WebKit") == true)
        #expect(f.defaults.persistentDomain(forName: f.suite)?.isEmpty ?? true)
        #expect(!f.exists("Data/Library/Application Support/Itamae"))
    }

    @Test func 途中のフォルダが外へのリンクなら外を消さない() throws {
        let f = try Fixture(); defer { f.clean() }
        try f.write("real/Itamae/state.json")
        try f.write("caches/keep")
        for (link, target) in [("Data/Library/Application Support", "real"), ("Data/Library/Caches", "caches")] {
            try FileManager.default.removeItem(at: f.base.appending(path: link))
            try FileManager.default.createSymbolicLink(at: f.base.appending(path: link),
                                                       withDestinationURL: f.base.appending(path: target))
        }
        f.whileNotifying = { f.events.append("notify") }
        f.run()
        #expect(f.exists("real/Itamae/state.json") && f.exists("caches/keep"))
        #expect(f.events == ["stop", "notifications", "notify", "terminate"])
    }

    @Test func 消した後に保存も通信の結果も書き戻さない() async throws {
        let f = try Fixture(); defer { f.clean() }
        let folder = f.root.appending(path: "Library/Application Support/Itamae", directoryHint: .isDirectory)
        try FileManager.default.removeItem(at: folder)
        let transport = HeldTransport()
        let model = AppModel(directory: folder, transport: transport, preferences: Preferences(defaults: f.defaults),
                             version: "0.1.0", now: { Date() })
        model.toggleFavorite(Board(name: "ソフト", host: "egg.5ch.io", directory: "software"))
        let loading = Task { await model.start() }
        while await !transport.isHolding { await Task.yield() }
        f.stop = { model.discard() }
        f.run()

        await transport.go()
        await loading.value
        model.toggleFavorite(Board(name: "雑談", host: "egg.5ch.io", directory: "zatsu"))
        model.flush()
        #expect(model.saveTask == nil && !f.exists("Data/Library/Application Support/Itamae"))
    }

    @Test func ウインドウの位置と分割の幅を覚えるのをやめる() {
        let split = NSSplitViewController()
        split.splitViewItems = [NSSplitViewItem(viewController: NSViewController())]
        split.splitViewItems[0].viewController.view = NSView()
        let window = NSWindow(contentViewController: split)
        window.isReleasedWhenClosed = false
        let name = "ItamaeTests.\(UUID().uuidString)"
        window.setFrameAutosaveName(name)
        split.splitView.autosaveName = name
        Uninstaller.forgetLayout(of: [window])
        #expect(window.frameAutosaveName.isEmpty && (split.splitView.autosaveName ?? "").isEmpty && !window.isRestorable)
        NSWindow.removeFrame(usingName: name)
    }

    @Test func Sandboxの入れ物の外では使わない() {
        // テストの本体は Sandbox の中なので、本物の判定も通る（パスを調べるだけ）
        #expect(Uninstaller.isContainer(.homeDirectory, of: Bundle.main.bundleIdentifier ?? ""))
        let id = "io.example.app"
        #expect(Uninstaller.isContainer(URL(filePath: "/Users/a/Library/Containers/\(id)/Data"), of: id))
        #expect(!Uninstaller.isContainer(URL(filePath: "/Users/a"), of: id))
        #expect(!Uninstaller.isContainer(URL(filePath: "/Users/a/Library/Containers/other/Data"), of: id))
    }

    @Test func メニューバーには置かない() throws {
        let items = try #require(NSApp.mainMenu).items.flatMap { $0.submenu?.items ?? [] }
        // AppKit も「ウインドウをセットから削除」を足すので、題名の「削除」だけでは判定しない
        let found = items.filter { $0.title.contains("いたまえを削除") || $0.action == #selector(AppDelegate.uninstall(_:)) }
            .map { "\($0.menu?.title ?? "?")/\($0.title) \($0.action.map { "\($0)" } ?? "-")" }
        #expect(!items.isEmpty && found.isEmpty, "\(found)")
        let app = try #require(NSApp.mainMenu?.items.first?.submenu).items
        #expect(!zip(app, app.dropFirst()).contains { $0.isSeparatorItem && $1.isSeparatorItem })
    }

    @Test func 更新の途中は削除せず理由を出し終われば削除できる() throws {
        let f = try Fixture(); defer { f.clean() }
        f.updating = true
        f.run()
        #expect(f.untouched && f.events.isEmpty)
        #expect(f.messages == ["今は削除できません\n更新の途中です。いたまえをいったん終了してから、もう一度選んでください（更新の準備ができていれば、終了のときに入ります）。"])
        f.updating = false
        f.run()
        #expect(f.events.contains("terminate"))
    }
}
