import AppKit
import ItamaeCore

extension MainWindowController {
    // MARK: - ツールバー

    // 区切りは左右に並べたときだけ。右に置いたスレ一覧のボタンは、区切りの右に回す
    private func identifiers(_ position: Preferences.ThreadListPosition) -> [NSToolbarItem.Identifier] {
        let threads = [Item.sort, Item.newThread, Item.searchAll, Item.search]
        let post = [.flexibleSpace, Item.progress, Item.autoRefresh, Item.autoScroll, Item.mode, Item.compose]
        let columns: [NSToolbarItem.Identifier] = switch position {
        case .left: threads + [Item.posts] + post
        case .right: post + [Item.posts] + threads
        case .top, .bottom: threads + post
        }
        return [.toggleSidebar, .sidebarTrackingSeparator] + columns
    }

    func arrange(_ position: Preferences.ThreadListPosition) {
        guard content.position != position, let toolbar = window?.toolbar else { return }
        // 検索欄は外すと入力先が外れるので置いたままにし、ほかの項目を入れ直す
        let fixed = [.toggleSidebar, .sidebarTrackingSeparator, Item.search]
        // 区切りは縦の分割にしか付けられないので、向きを変える前に外す
        if let index = toolbar.items.firstIndex(where: { $0.itemIdentifier == Item.posts }) { toolbar.removeItem(at: index) }
        // 行の高さと上の余白が変わるので、スレ一覧は先頭の行で読んでいる所を覚える
        let table = threadList.table, clip = table.enclosingScrollView?.contentView
        let edge = clip.map { $0.bounds.minY + $0.contentInsets.top } ?? 0
        let top = table.row(at: NSPoint(x: 1, y: edge + 1))
        let gap = top < 0 ? 0 : table.rect(ofRow: top).minY - edge
        content.arrange(position)
        if let clip, top >= 0 {
            table.scroll(NSPoint(x: 0, y: table.rect(ofRow: top).minY - gap - clip.contentInsets.top))
        }
        // 高さが変わると末尾から離れるので、追いかけていれば戻る
        if posts.isFollowing {
            posts.view.layoutSubtreeIfNeeded()
            posts.follow()
        }
        for index in toolbar.items.indices.reversed() where !fixed.contains(toolbar.items[index].itemIdentifier) {
            toolbar.removeItem(at: index)
        }
        for (index, identifier) in identifiers(position).enumerated() where !fixed.contains(identifier) {
            toolbar.insertItem(withItemIdentifier: identifier, at: index)
        }
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        identifiers(preferences.threadListPosition)
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        identifiers(.left)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                 willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        switch identifier {
        case Item.sort:
            let item = NSMenuToolbarItem(itemIdentifier: identifier)
            item.label = "並べ替え"
            item.toolTip = "並べ替え"
            item.image = NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "並べ替え")
            let menu = NSMenu()
            for (index, sort) in Self.sorts.enumerated() {
                let entry = menu.addItem(withTitle: sort.1, action: #selector(sortThreads(_:)), keyEquivalent: "")
                entry.target = self
                entry.tag = index
            }
            menu.addItem(.separator())
            for (index, title) in Self.directions(preferences.threadSort).enumerated() {
                let entry = menu.addItem(withTitle: title, action: #selector(sortDirection(_:)), keyEquivalent: "")
                entry.target = self
                entry.tag = index
            }
            item.menu = menu
            return item
        case Item.newThread:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "スレを立てる"
            item.image = NSImage(systemSymbolName: "plus.bubble", accessibilityDescription: "スレを立てる")
            item.isBordered = true
            item.target = self
            item.action = #selector(openNewThread(_:))
            showHint(item)
            return item
        case Item.searchAll:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "全板のスレタイ検索"
            item.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "全板のスレタイ検索")
            item.isBordered = true
            item.target = self
            item.action = #selector(searchAllThreads(_:))
            showHint(item)
            return item
        case Item.search:
            return search
        case Item.posts:
            return NSTrackingSeparatorToolbarItem(identifier: identifier, splitView: content.splitView, dividerIndex: 0)
        case Item.progress:
            return progress
        case Item.mode:
            return mode
        case Item.autoRefresh, Item.autoScroll:
            let item = NSToolbarItem(itemIdentifier: identifier)
            let button = identifier == Item.autoRefresh ? refreshButton : followButton
            item.label = button.accessibilityLabel() ?? ""
            item.view = button
            return item
        case Item.compose:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "書き込む"
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "書き込む")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleCompose(_:))
            showHint(item)
            return item
        default:
            return nil
        }
    }

    // MARK: - キー

    /// メニューと、画面に書いたキーを今の割り当てにする
    func applyShortcuts() {
        if let mainMenu { Command.apply(preferences.shortcuts, to: mainMenu) }
        window?.toolbar?.items.forEach(showHint)
        updateToggles()
        posts.tabBar.add.toolTip = "新しいタブ" + preferences.hint(.newTab)
        // 案内の文を作り直す
        threadList.isBoardsHidden = threadList.isBoardsHidden
    }

    private func showHint(_ item: NSToolbarItem) {
        let command: Command? = switch item.itemIdentifier {
        case Item.newThread: .newThread
        case Item.searchAll: .searchAll
        case Item.compose: .compose
        default: nil
        }
        if let command { item.toolTip = item.label + preferences.hint(command) }
    }

    // 入力のたびと、×で消したときに呼ばれる
    @objc func filterThreads(_ sender: NSSearchField) {
        model.filter = sender.stringValue
    }

    @objc private func toggleCompose(_ sender: Any?) {
        if posts.isComposeOpen { posts.closeCompose() } else { posts.openCompose() }
    }

    // オンは押し込んだ形と強調の色の両方で見せる
    func updateToggles() {
        for (button, isOn) in [(refreshButton, preferences.autoRefresh), (followButton, posts.isFollowing)] {
            button.state = isOn ? .on : .off
            button.contentTintColor = isOn ? .controlAccentColor : nil
        }
        followButton.isEnabled = posts.canFollow
        refreshButton.toolTip = "スレとスレ一覧の自動更新" + preferences.hint(.autoRefresh)
        followButton.toolTip = "自動スクロール" + preferences.hint(.autoScroll)
    }
}
