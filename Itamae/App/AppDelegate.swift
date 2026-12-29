import AppKit
import ItamaeCore

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel?
    private var mainWindow: MainWindowController?
    private var preferences: Preferences?
    private var settingsWindow: SettingsWindowController?
    private lazy var creditsWindow = CreditsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        // テストの土台として起動したときは、利用者の保存データに触れない
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        let preferences = Preferences(defaults: .standard)
        let model = AppModel(directory: .applicationSupportDirectory.appending(path: "Itamae", directoryHint: .isDirectory),
                             transport: URLSessionTransport(session: URLSession(configuration: Self.sessionConfiguration())),
                             preferences: preferences, version: AppInfo.version, now: { Date() })
        self.model = model
        self.preferences = preferences
        _ = preferences.followAppearance()
        mainWindow = MainWindowController(model: model, preferences: preferences)
        mainWindow?.showWindow(nil)
        mainWindow?.start()
    }

    // Cookie は Sandbox の中なのでこのアプリ専用。通信先を限っているので、ほかの Cookie は入らない
    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = .shared
        configuration.urlCache = nil
        return configuration
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.flush()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { mainWindow?.showWindow(nil) }
        return true
    }

    @objc func openSettings(_ sender: Any?) {
        guard let model, let preferences else { return }
        let window = settingsWindow ?? SettingsWindowController(model: model, preferences: preferences, cookies: .shared)
        settingsWindow = window
        window.showWindow(nil)
    }

    @objc func openAbout(_ sender: Any?) {
        creditsWindow.showWindow(nil)
    }

    // xib を使わないので、Mac 標準のキー（⌘Q ⌘W ⌘C ⌘A など）もここで用意する
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            menu.items = items
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
            NSMenuItem(title: title, action: action, keyEquivalent: key)
        }
        add("いたまえ", [
            item("いたまえについて", #selector(openAbout(_:)), ""),
            .separator(),
            item("設定…", #selector(openSettings(_:)), ","),
            .separator(),
            item("いたまえを隠す", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("いたまえを終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("ファイル", [
            item("書き込む", #selector(MainWindowController.openCompose(_:)), "n"),
            item("新しいスレを立てる…", #selector(MainWindowController.openNewThread(_:)), "N"),
            item("送信", #selector(MainWindowController.submitPost(_:)), "\r"),
            .separator(),
            item("お気に入りに追加", #selector(MainWindowController.toggleFavorite(_:)), "d"),
            .separator(),
            item("閉じる", #selector(NSWindow.performClose(_:)), "w"),
        ])
        add("編集", [
            item("取り消す", Selector(("undo:")), "z"),
            item("やり直す", Selector(("redo:")), "Z"),
            .separator(),
            item("カット", #selector(NSText.cut(_:)), "x"),
            item("コピー", #selector(NSText.copy(_:)), "c"),
            item("ペースト", #selector(NSText.paste(_:)), "v"),
            item("すべてを選択", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("表示", [
            item("ツリーで表示", #selector(MainWindowController.toggleTree(_:)), "T"),
            .separator(),
            item("自動更新", #selector(MainWindowController.toggleAutoRefresh(_:)), "R"),
            item("自動スクロール", #selector(MainWindowController.toggleAutoScroll(_:)), "L"),
        ])
        add("ウインドウ", [item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.windowsMenu = main.items.last?.submenu
        return main
    }
}
