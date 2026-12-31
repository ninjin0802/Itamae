import AppKit

extension AppDelegate {
    // xib を使わないので、Mac 標準のキー（⌘Q ⌘W ⌘C ⌘A など）もここで用意する。キーを変えられる操作は Command にある
    func makeMainMenu() -> NSMenu {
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
        func command(_ command: Command, _ title: String) -> NSMenuItem { command.menuItem(title) }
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
            item("新しい版を確かめる…", #selector(checkForUpdates(_:)), ""),
            .separator(),
            item("設定…", #selector(openSettings(_:)), ","),
            .separator(),
            item("いたまえを隠す", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("いたまえを終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("ファイル", [
            command(.compose, "書き込む"),
            command(.newThread, "新しいスレを立てる…"),
            item("送信", #selector(MainWindowController.submitPost(_:)), "\r"),
            command(.newTab, "新しいタブ"),
            .separator(),
            command(.favorite, "お気に入りに追加"),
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
            command(.filterThreads, "スレ名で絞り込む"),
            command(.searchBoards, "板を検索"),
            .separator(),
            command(.find, "スレ内を検索…"),
            command(.findNext, "次を検索"),
            command(.findPrevious, "前を検索"),
            command(.searchAll, "全板のスレタイ検索…"),
        ])
        add("表示", [
            command(.toggleBoards, "板一覧を隠す"),
            positions,
            .separator(),
            command(.tree, "ツリーで表示"),
            .separator(),
            command(.autoRefresh, "自動更新"),
            command(.autoScroll, "自動スクロール"),
            .separator(),
            command(.refresh, "更新"),
        ])
        add("移動", [
            command(.focusBoards, "板一覧へ"),
            command(.focusThreads, "スレ一覧へ"),
            command(.focusPosts, "レスへ"),
            .separator(),
            command(.previousThread, "前のスレ"),
            command(.nextThread, "次のスレ"),
            .separator(),
            command(.nextTab, "次のタブ"),
            command(.previousTab, "前のタブ"),
            .separator(),
            command(.nextPost, "次のレス"),
            command(.previousPost, "前のレス"),
            command(.newPost, "最初の新着レス"),
            command(.reply, "選んだレスに返信"),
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
