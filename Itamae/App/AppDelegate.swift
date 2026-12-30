import AppKit
import ItamaeCore
import Observation
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var model: AppModel?
    private var mainWindow: MainWindowController?
    private var replyWatch: ReplyWatch?
    private var preferences: Preferences?
    private var settingsWindow: SettingsWindowController?
    private lazy var creditsWindow = CreditsWindowController()
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        // テストの土台として起動したときは、利用者の保存データに触れない
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else {
            // テストは窓を続けて出し入れする。開閉の動き（別スレッドの NSAnimation）が重なると QuartzCore の中で止まる
            UserDefaults.standard.register(defaults: ["NSAutomaticWindowAnimationsEnabled": false])
            return
        }
        MediaContext.cookies = .shared
        // 前の起動で消し切れなかった分
        MediaContext.dropVideoCookies()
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
        watchReplies(model, preferences)
    }

    private func watchReplies(_ model: AppModel, _ preferences: Preferences) {
        let watch = ReplyWatch(model: model, preferences: preferences, now: { Date() })
        let center = UNUserNotificationCenter.current()
        center.delegate = watch
        watch.authorize = { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        watch.send = { request in Task { try? await UNUserNotificationCenter.current().add(request) } }
        watch.open = { [weak self] id, host, number in
            self?.mainWindow?.showWindow(nil)
            NSApp.activate()
            self?.mainWindow?.posts.jump(to: number, in: id)
            await self?.model?.open(id, host: host)
        }
        replyWatch = watch
    }

    // Cookie は Sandbox の中なのでこのアプリ専用。通信先を限っているので、ほかの Cookie は入らない
    static func sessionConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = .shared
        configuration.urlCache = nil
        return configuration
    }

    /// 送信中の終了で聞く。true は返事を待つ
    var askWhileSending: () -> Bool = {
        let alert = NSAlert()
        alert.messageText = "書き込みを送っています"
        alert.informativeText = "今終了すると、書き込めたか分からなくなります。"
        alert.addButton(withTitle: "終わるまで待つ")
        alert.addButton(withTitle: "終了する")
        return alert.runModal() == .alertFirstButtonReturn
    }
    var terminate: () -> Void = { NSApp.terminate(nil) }
    private(set) var waiting: Task<Void, Never>?
    /// 終了を待っていた送信が書き込めなかったときに、内容を見せる
    lazy var reveal: (AppModel.Unsent) -> Void = { [weak self] unsent in
        NSApp.activate()
        self?.mainWindow?.showWindow(nil)
        self?.mainWindow?.reveal(unsent)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model.map(terminationReply) ?? .terminateNow
    }

    // `.terminateLater` はモーダルの実行ループになり、返事の処理が進むか確かめにくいので、いったん取り消して後で閉じる
    func terminationReply(_ model: AppModel) -> NSApplication.TerminateReply {
        waiting?.cancel()
        guard model.isSending, askWhileSending() else { return .terminateNow }
        waiting = Task { [weak self] in
            for await isSending in Observations({ model.isSending }) where !isSending { break }
            guard !Task.isCancelled else { return }
            // 書き込めていなければ閉じず、何が起きたかを見せる
            if let unsent = model.unsent { self?.reveal(unsent) } else { self?.terminate() }
        }
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.flush()
        MediaContext.dropVideoCookies()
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

    @objc func openReleases(_ sender: Any?) {
        openURL(CreditsWindowController.repository.appending(path: "releases"))
    }

    // テストで起動した本体は model がないので、ここから先へ進まない
    @objc func uninstall(_ sender: Any?) {
        guard let model, let identifier = Bundle.main.bundleIdentifier else { return }
        func alert(_ title: String, _ message: String) -> NSAlert {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = message
            return alert
        }
        guard Uninstaller.isContainer(.homeDirectory, of: identifier) else {
            _ = alert("削除できません", "このアプリ専用のフォルダが見つかりません。").runModal()
            return
        }
        Uninstaller(
            root: .homeDirectory, defaults: .standard, domain: identifier, cookies: .shared, cache: .shared,
            removeNotifications: {
                UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
                UNUserNotificationCenter.current().removeAllDeliveredNotifications()
            },
            isSending: { model.isSending },
            isRunningElsewhere: {
                NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                    .contains { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            },
            confirm: { message in
                let question = alert("いたまえを削除しますか？", message)
                question.addButton(withTitle: "キャンセル")
                question.addButton(withTitle: "削除して終了").hasDestructiveAction = true
                return question.runModal() == .alertSecondButtonReturn
            },
            notify: { _ = alert($0, $1).runModal() },
            stop: { [weak self] in
                model.discard()
                self?.replyWatch?.stop()
                self?.replyWatch = nil
                self?.mainWindow?.posts.media.reset()
                MediaContext.cookies = nil
                Uninstaller.forgetLayout(of: NSApp.windows)
            },
            reveal: { NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL]) },
            terminate: terminate
        ).run()
    }

    // xib を使わないので、Mac 標準のキー（⌘Q ⌘W ⌘C ⌘A など）もここで用意する
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        func add(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            menu.items = items
            main.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        func item(_ title: String, _ action: Selector, _ key: String,
                  _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }
        func arrow(_ key: Int) -> String { String(UnicodeScalar(UInt16(key))!) }
        let positions = NSMenuItem(title: "スレ一覧の位置", action: nil, keyEquivalent: "")
        positions.submenu = NSMenu(title: positions.title)
        for (index, position) in MainWindowController.positions.enumerated() {
            let entry = item(position.1, #selector(MainWindowController.selectThreadListPosition(_:)), "")
            entry.tag = index
            positions.submenu?.addItem(entry)
        }
        add("いたまえ", [
            item("いたまえについて", #selector(openAbout(_:)), ""),
            item("新しい版を確かめる…", #selector(openReleases(_:)), ""),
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
            item("新しいタブ", #selector(MainWindowController.newTab(_:)), "t"),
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
            .separator(),
            item("スレ名で絞り込む", #selector(MainWindowController.searchThreads(_:)), "f", [.command, .option]),
            item("板を検索", #selector(MainWindowController.searchBoards(_:)), "b", [.command, .option]),
            .separator(),
            item("スレ内を検索…", #selector(MainWindowController.findInThread(_:)), "f"),
            item("次を検索", #selector(MainWindowController.findNext(_:)), "g"),
            item("前を検索", #selector(MainWindowController.findPrevious(_:)), "G"),
            item("全板のスレタイ検索…", #selector(MainWindowController.searchAllThreads(_:)), "F"),
        ])
        add("表示", [
            item("板一覧を隠す", #selector(MainWindowController.toggleBoards(_:)), "s", [.command, .control]),
            positions,
            .separator(),
            item("ツリーで表示", #selector(MainWindowController.toggleTree(_:)), "T"),
            .separator(),
            item("自動更新", #selector(MainWindowController.toggleAutoRefresh(_:)), "R"),
            item("自動スクロール", #selector(MainWindowController.toggleAutoScroll(_:)), "L"),
            .separator(),
            item("更新", #selector(MainWindowController.refresh(_:)), "r"),
        ])
        // 単独のキーは入力欄より先にメニューが取るので、キーは題名で見せて MainWindowController が受ける
        add("移動", [
            item("板一覧へ", #selector(MainWindowController.focusBoards(_:)), "1"),
            item("スレ一覧へ", #selector(MainWindowController.focusThreads(_:)), "2"),
            item("レスへ", #selector(MainWindowController.focusPosts(_:)), "3"),
            .separator(),
            item("前のスレ", #selector(MainWindowController.previousThread(_:)), "["),
            item("次のスレ", #selector(MainWindowController.nextThread(_:)), "]"),
            .separator(),
            item("次のタブ", #selector(MainWindowController.nextTab(_:)), "\t", .control),
            // ⇧Tab の文字は、Tab ではなく BackTab になる
            item("前のタブ", #selector(MainWindowController.previousTab(_:)), "\u{19}", [.control, .shift]),
            .separator(),
            item("次のレス（J）", #selector(MainWindowController.nextPost(_:)), ""),
            item("前のレス（K）", #selector(MainWindowController.previousPost(_:)), ""),
            item("最初の新着レス（N）", #selector(MainWindowController.jumpToNewPost(_:)), ""),
            item("選んだレスに返信（R）", #selector(MainWindowController.replyToSelectedPost(_:)), ""),
            item("1画面進む（Space）", #selector(MainWindowController.pageForward(_:)), ""),
            item("1画面戻る（⇧Space）", #selector(MainWindowController.pageBackward(_:)), ""),
            .separator(),
            // 入力欄にいる間は、標準の「文章の先頭 / 末尾へ」になる
            item("先頭へ", #selector(NSResponder.moveToBeginningOfDocument(_:)), arrow(NSUpArrowFunctionKey)),
            item("末尾へ", #selector(NSResponder.moveToEndOfDocument(_:)), arrow(NSDownArrowFunctionKey)),
        ])
        add("ウインドウ", [item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.windowsMenu = main.items.last?.submenu
        return main
    }
}
