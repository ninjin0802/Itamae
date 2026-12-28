import AppKit

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    private var mainWindow: MainWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        mainWindow = MainWindowController()
        mainWindow?.showWindow(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { mainWindow?.showWindow(nil) }
        return true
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
            item("いたまえを隠す", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("いたまえを終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("ファイル", [item("閉じる", #selector(NSWindow.performClose(_:)), "w")])
        add("編集", [
            item("取り消す", Selector(("undo:")), "z"),
            item("やり直す", Selector(("redo:")), "Z"),
            .separator(),
            item("カット", #selector(NSText.cut(_:)), "x"),
            item("コピー", #selector(NSText.copy(_:)), "c"),
            item("ペースト", #selector(NSText.paste(_:)), "v"),
            item("すべてを選択", #selector(NSText.selectAll(_:)), "a"),
        ])
        add("ウインドウ", [item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m")])
        NSApp.windowsMenu = main.items.last?.submenu
        return main
    }
}
