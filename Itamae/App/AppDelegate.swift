import AppKit
import ItamaeCore
import Observation
import UserNotifications

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var model: AppModel?
    private var mainWindow: MainWindowController?
    private var replyWatch: ReplyWatch?
    private var preferences: Preferences?
    private var settingsWindow: SettingsWindowController?
    private lazy var creditsWindow = CreditsWindowController()
    private var appUpdater: AppUpdater?
    var updater: (any Updating)?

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
        startUpdater(model)
    }

    private func startUpdater(_ model: AppModel) {
        guard AppUpdater.isConfigured(publicKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) else { return }
        let appUpdater = AppUpdater { [weak self] install in self?.postponeRelaunch(model, install) ?? false }
        self.appUpdater = appUpdater
        updater = appUpdater.updater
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
    /// 書き込めていないものがあるまま更新する前に聞く。true は更新する
    var askBeforeInstall: () -> Bool = {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = "書き込めていないものがあります"
        alert.informativeText = """
            更新して開き直すと、確認画面やエラーの表示は消えます。書いた内容は下書きに残ります。
            「内容を見る」を選ぶと、更新はいたまえを終了するときに入ります。
            """
        alert.addButton(withTitle: "内容を見る")
        alert.addButton(withTitle: "更新して開き直す")
        return alert.runModal() == .alertSecondButtonReturn
    }
    /// 終了の待ちと、更新の入れ替えの待ち。互いに取り消さない
    private(set) var waiting: Task<Void, Never>?
    private(set) var installWaiting: Task<Void, Never>?
    private var isQuitWaiting = false
    /// 終了を待つと決めた回の入れ替えは、終了に任せる（二度呼ばず、聞くことも重ねない）
    private var leavesInstallToQuit = false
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
        isQuitWaiting = true
        leavesInstallToQuit = true
        afterSending(model) { [weak self] in self?.terminate() }
        return .terminateCancel
    }

    /// 更新の入れ替えは、書き込みの返事がそろうまで待たせる。呼ばなかった `install` の分は、終了のときに Sparkle が入れ替える
    func postponeRelaunch(_ model: AppModel, _ install: @escaping () -> Void) -> Bool {
        guard model.isSending else { return false }
        installWaiting?.cancel()
        leavesInstallToQuit = isQuitWaiting
        let failures = model.failures
        installWaiting = Task { [weak self] in
            for await isSending in Observations({ model.isSending }) where !isSending { break }
            guard !Task.isCancelled, let self, !leavesInstallToQuit else { return }
            if model.unsent == nil, model.failures == failures { return install() }
            if askBeforeInstall() {
                install()
            } else if let unsent = model.unsent {
                reveal(unsent)
            }
        }
        return true
    }

    private func afterSending(_ model: AppModel, _ then: @escaping () -> Void) {
        waiting?.cancel()
        waiting = Task { [weak self] in
            for await isSending in Observations({ model.isSending }) where !isSending { break }
            guard !Task.isCancelled else { return }
            self?.isQuitWaiting = false
            // 書き込めていなければ閉じず、何が起きたかを見せる
            if let unsent = model.unsent { self?.reveal(unsent) } else { then() }
        }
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
        let window = settingsWindow ?? SettingsWindowController(model: model, preferences: preferences, cookies: .shared, updater: updater)
        settingsWindow = window
        window.showWindow(nil)
    }

    @objc func openAbout(_ sender: Any?) {
        creditsWindow.showWindow(nil)
    }

    @objc func checkForUpdates(_ sender: Any?) {
        updater?.checkForUpdates()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(checkForUpdates(_:)) || updater?.canCheckForUpdates == true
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
            isUpdating: { [weak self] in self?.updater?.sessionInProgress == true },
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
                // 一部が残ってアプリを使い続けても、確認して設定を書き戻さないようにする
                self?.appUpdater?.disable()
                self?.updater = nil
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
}
