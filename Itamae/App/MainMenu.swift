import AppKit

extension AppDelegate {
    // xib を使わないので、Mac 標準のキー（⌘Q ⌘W ⌘C ⌘A など）もここで用意する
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
