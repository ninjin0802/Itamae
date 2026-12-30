import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// US と JIS で共通のキーコード
private let codes: [String: UInt16] = ["a": 0, "d": 2, "j": 38, "k": 40, "n": 45, "r": 15, "w": 13, "x": 7, "t": 17,
                                       "\t": 48, "\r": 36, " ": 49, "delete": 51, "esc": 53]

@MainActor private func key(_ name: String, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) throws -> NSEvent {
    let characters = name == "delete" ? "\u{7f}" : name == "esc" ? "\u{1b}" : name
    let code = try #require(codes[name])
    return try #require(NSEvent.keyEvent(
        with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
        context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false,
        keyCode: code))
}

private extension Main {
    var window: NSWindow { controller.window! }

    /// 本体のメニューはほかのテストも使うので、変えるテストは自分のメニューに向ける
    func ownMenu() -> NSMenu {
        let windows = NSApp.windowsMenu
        let menu = AppDelegate().makeMainMenu()
        NSApp.windowsMenu = windows
        controller.mainMenu = menu
        return menu
    }

    func press(_ name: String, _ flags: NSEvent.ModifierFlags = []) throws {
        window.sendEvent(try key(name, flags, in: window))
    }
}

private func item(_ menu: NSMenu, _ command: Command) throws -> NSMenuItem {
    let items = menu.items.flatMap { $0.submenu?.items ?? [] }
    return try #require(items.first { $0.identifier?.rawValue == command.rawValue })
}

/// 設定の「キー」のタブで、欄を押してからキーを押す
@MainActor private final class Pane {
    let screen: Screen
    let settings: SettingsWindowController
    var keys: KeySettings { settings.keys }
    var preferences: Preferences { screen.preferences }

    init() {
        screen = Screen()
        settings = SettingsWindowController(model: screen.model, preferences: screen.preferences,
                                            cookies: URLSessionConfiguration.ephemeral.httpCookieStorage!)
        // 欄がウインドウに載るように、「キー」のタブを選んでおく
        settings.tabs.selectedTabViewItemIndex = settings.tabs.tabViewItems.count - 1
        _ = keys.view
    }

    func press(_ command: Command, _ name: String, _ flags: NSEvent.ModifierFlags = []) throws {
        if keys.recording != command { try #require(keys.fields[command]).performClick(nil) }
        _ = keys.handle(try key(name, flags, in: try #require(settings.window)))
    }

    func shown(_ command: Command) -> String? { keys.fields[command]?.title }

    func clean() {
        keys.stop()
        screen.clean()
    }
}

@MainActor struct KeySettingsTests {
    @Test func キーのタブは最後にあり変えられる26の操作を今のキーで並べる() throws {
        let p = Pane(); defer { p.clean() }
        #expect(p.settings.tabs.tabViewItems.last?.label == "キー")
        #expect(Command.allCases.count == 26 && p.keys.fields.count == 26)
        #expect(p.shown(.compose) == "⌘N" && p.shown(.newThread) == "⇧⌘N" && p.shown(.nextPost) == "J")
        #expect(p.shown(.previousTab) == "⌃⇧Tab" && p.shown(.toggleBoards) == "⌃⌘S")
        #expect(p.keys.fields[.compose]?.accessibilityLabel() == "書き込む、⌘N")
    }

    @Test func 欄を押してキーを押すとすぐ変わりモニターを外す() throws {
        let p = Pane(); defer { p.clean() }
        try #require(p.keys.fields[.compose]).performClick(nil)
        #expect(p.keys.monitor != nil && p.shown(.compose) == "キーを押してください")
        try p.press(.compose, "w", [.command, .shift])
        #expect(p.keys.monitor == nil && p.keys.recording == nil && p.shown(.compose) == "⇧⌘W")
        #expect(p.preferences.shortcutOverrides == ["compose": "⇧⌘w"])
    }

    @Test func 重なるキーは登録せず使っている操作を知らせる() throws {
        let p = Pane(); defer { p.clean() }
        for (name, flags, message) in [
            ("n", NSEvent.ModifierFlags.command, "⌘N は「書き込む」で使っています"),
            ("j", [], "J は「次のレス」で使っています"),
            ("w", .command, "⌘W は「閉じる」で使っています"),
            ("\r", .command, "⌘Return は「送信」で使っています"),
            (" ", .command, "⌘Space は macOS で使っています"),
            ("\t", [.command, .shift], "⇧⌘Tab は macOS で使っています"),
        ] {
            try p.press(.refresh, name, flags)
            #expect(p.keys.notice.stringValue == message)
            #expect(p.preferences.shortcutOverrides.isEmpty, "\(message)")
        }
    }

    @Test func 入力や編集とぶつかるキーは理由を出して断る() throws {
        let p = Pane(); defer { p.clean() }
        for (name, flags) in [("x", NSEvent.ModifierFlags.option), ("x", .control), ("x", [.control, .option]),
                              ("x", .shift), (" ", []), ("\r", []), ("\t", []), ("\t", .option)] {
            try p.press(.refresh, name, flags)
            #expect(!p.keys.notice.stringValue.isEmpty && p.preferences.shortcutOverrides.isEmpty, "\(name) \(flags)")
            #expect(p.keys.recording == .refresh)
        }
    }

    @Test func Deleteでなしにしてescと欄の押し直しはやめる() throws {
        let p = Pane(); defer { p.clean() }
        try p.press(.compose, "esc")
        #expect(p.keys.monitor == nil && p.shown(.compose) == "⌘N")
        try #require(p.keys.fields[.compose]).performClick(nil)
        try #require(p.keys.fields[.compose]).performClick(nil)
        #expect(p.keys.monitor == nil && p.keys.recording == nil)
        try p.press(.compose, "delete")
        #expect(p.keys.monitor == nil && p.shown(.compose) == "なし")
        #expect(p.keys.fields[.compose]?.accessibilityLabel() == "書き込む、なし")
        #expect(p.preferences.shortcutOverrides == ["compose": ""])
    }

    @Test func 窓を閉じるとやめる() throws {
        let p = Pane(); defer { p.clean() }
        try #require(p.keys.fields[.compose]).performClick(nil)
        p.settings.window?.close()
        #expect(p.keys.monitor == nil && p.keys.recording == nil)
    }

    @Test func 二つの戻すボタンでキーも初期に戻る() throws {
        let p = Pane(); defer { p.clean() }
        try p.press(.compose, "x")
        p.keys.reset.performClick(nil)
        #expect(p.preferences.shortcutOverrides.isEmpty && p.shown(.compose) == "⌘N")
        try p.press(.compose, "x")
        p.settings.reset.performClick(nil)
        #expect(p.preferences.shortcutOverrides.isEmpty)
        #expect(Preferences(defaults: UserDefaults(suiteName: p.screen.suite)!).shortcuts[.compose]?.display == "⌘N")
    }

    @Test func 変えた分だけを保存して読み直せて初期と同じにすると消える() throws {
        let p = Pane(); defer { p.clean() }
        try p.press(.nextPost, "x")
        try p.press(.previousPost, "j")
        try p.press(.refresh, "delete")
        let defaults = UserDefaults(suiteName: p.screen.suite)!
        #expect(defaults.dictionary(forKey: "shortcuts") as? [String: String]
                == ["nextPost": "x", "previousPost": "j", "refresh": ""])
        let loaded = Preferences(defaults: defaults).shortcuts
        #expect(loaded[.nextPost]?.display == "X" && loaded[.previousPost]?.display == "J" && loaded[.refresh] == nil)
        try p.press(.previousPost, "k")
        try p.press(.nextPost, "j")
        try p.press(.refresh, "r", .command)
        #expect(defaults.object(forKey: "shortcuts") == nil)
    }

    @Test func 壊れた保存値は無視し変えた値は別の操作の初期のキーより先() {
        let s = Screen(); defer { s.clean() }
        let defaults = UserDefaults(suiteName: s.suite)!
        let saved: [String: Any] = [
            "compose": "⌥x", "newTab": 3, "favorite": "⌘w", "find": "x", "findNext": "x", "quit": "⌘y",
            "nextPost": "k", "refresh": "⇧x", "tree": "abc",
        ]
        defaults.set(saved, forKey: "shortcuts")
        let keys = Preferences(defaults: defaults).shortcuts
        for command in [Command.compose, .newTab, .favorite, .findNext, .refresh, .tree] {
            #expect(keys[command] == command.initial, "\(command)")
        }
        #expect(keys[.find]?.display == "X")
        #expect(keys[.nextPost]?.display == "K" && keys[.previousPost] == nil)
        defaults.set("壊れている", forKey: "shortcuts")
        #expect(Preferences(defaults: defaults).shortcuts[.compose] == Command.compose.initial)
    }

    @Test func 変えたキーが効き元のキーは効かず入力欄では文字になる() async throws {
        let m = Main(); defer { m.clean() }
        let menu = m.ownMenu()
        try await m.open(60)
        m.preferences.shortcutOverrides = ["nextPost": "x", "previousPost": "⌘y", "compose": "a", "newPost": ""]
        try await m.wait { (try? item(menu, .nextPost).title) == "次のレス（X）" }
        #expect(try item(menu, .previousPost).title == "前のレス" && item(menu, .previousPost).keyEquivalent == "y")
        #expect(try item(menu, .compose).title == "書き込む（A）" && item(menu, .compose).keyEquivalent == "")
        #expect(try item(menu, .newPost).title == "最初の新着レス")

        #expect(m.window.makeFirstResponder(m.posts.text))
        try m.press("j")
        #expect(m.posts.selectedPost == nil)
        try m.press("x", .shift)
        #expect(m.posts.selectedPost == nil)
        try m.press("x")
        #expect(m.posts.selectedPost == 1)
        try m.press("a")
        let body = m.posts.composer.body
        #expect(m.window.firstResponder === body && body.string == "")
        try m.press("a"); try m.press("x")
        #expect(body.string == "ax" && m.posts.selectedPost == 1)
    }

    @Test func 無効な操作は一文字のキーでも動かない() throws {
        let m = Main(); defer { m.clean() }
        m.preferences.shortcutOverrides = ["compose": "a"]
        #expect(m.window.makeFirstResponder(m.controller.threadList.table))
        try m.press("a")
        #expect(!m.posts.isComposeOpen)
    }

    @Test func コントロールタブは割り当てた操作を動かし外すと標準に任せる() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(3)
        func handled() throws -> Bool { m.controller.handleKey(try key("\t", .control, in: m.window)) }
        #expect(try handled())
        #expect(!m.posts.isComposeOpen)
        m.preferences.shortcutOverrides = ["nextTab": "⌘y", "compose": "⌃\t"]
        #expect(try handled())
        #expect(m.posts.isComposeOpen)
        m.preferences.shortcutOverrides = ["nextTab": ""]
        #expect(try !handled())
    }

    @Test func 画面に出すキーも今の割り当てに合わせる() async throws {
        let m = Main(); defer { m.clean() }
        let menu = m.ownMenu()
        func tip(_ identifier: NSToolbarItem.Identifier) -> String? {
            m.window.toolbar?.items.first { $0.itemIdentifier == identifier }?.toolTip
        }
        let add = m.posts.tabBar.add
        m.controller.threadList.isBoardsHidden = true
        m.preferences.shortcutOverrides = ["compose": "", "newThread": "x", "searchAll": "⌘y", "autoRefresh": "",
                                           "autoScroll": "⌥⌘l", "newTab": "", "toggleBoards": "", "favorite": "a"]
        try await m.wait { add.toolTip == "新しいタブ" }
        #expect(tip(MainWindowController.Item.compose) == "書き込む")
        #expect(tip(MainWindowController.Item.newThread) == "スレを立てる（X）")
        #expect(tip(MainWindowController.Item.searchAll) == "全板のスレタイ検索（⌘Y）")
        #expect(m.controller.refreshButton.toolTip == "スレとスレ一覧の自動更新")
        #expect(m.controller.followButton.toolTip == "自動スクロール（⌥⌘L）")
        #expect(m.controller.threadList.placeholder.stringValue == "板一覧を表示して、板を選んでください")
        // 題名が状態で変わる項目にも、一文字のキーを添える
        let favorite = try item(menu, .favorite)
        _ = m.controller.validateMenuItem(favorite)
        #expect(favorite.title == "お気に入りに追加（A）")
    }
}
