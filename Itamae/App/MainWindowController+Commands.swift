import AppKit
import ItamaeCore

extension MainWindowController {
    // MARK: - 移動

    private var canNavigate: Bool { window?.attachedSheet == nil && posts.viewer == nil }

    // 入力欄や検索欄、ボタンにいるときは渡さない
    func handleKey(_ event: NSEvent) -> Bool {
        let shortcut = Shortcut(event: event)
        let command = shortcut.flatMap { key in preferences.shortcuts.first { $0.value == key }?.key }
        // `⌃Tab` は、メニューより先にキー操作の移動に取られることがある
        if let command, shortcut?.isControlTab == true, canNavigate {
            run(command)
            return true
        }
        guard canNavigate, let window, let responder = window.firstResponder,
              [window, posts.text, threadList.table, sidebar.outline].contains(where: { $0 === responder }),
              event.modifierFlags.isDisjoint(with: [.command, .option, .control])
        else { return false }
        let shift = event.modifierFlags.contains(.shift)
        switch event.keyCode {
        // 板一覧の Space は分類の開閉
        case 49 where responder !== sidebar.outline: posts.page(shift ? -1 : 1)
        case 36, 76:
            guard responder === posts.text, posts.selectedPost != nil else { return false }
            posts.showReferences()
        default:
            guard let command, shortcut?.modifiers.isEmpty == true else { return false }
            run(command)
        }
        return true
    }

    // メニューで無効の操作は、キーでも動かさない
    private func run(_ command: Command) {
        if validateMenuItem(NSMenuItem(title: "", action: command.action, keyEquivalent: "")) {
            perform(command.action, with: nil)
        }
    }

    @objc func focusBoards(_ sender: Any?) {
        split.splitViewItems[0].isCollapsed = false
        window?.makeFirstResponder(sidebar.outline)
    }

    // 題名を状態に合わせるためにここで受け、動きは標準に任せる
    @objc func toggleBoards(_ sender: Any?) { split.toggleSidebar(sender) }

    @objc func searchBoards(_ sender: Any?) {
        split.splitViewItems[0].isCollapsed = false
        window?.makeFirstResponder(sidebar.field)
    }

    @objc func focusThreads(_ sender: Any?) { window?.makeFirstResponder(threadList.table) }

    @objc func focusPosts(_ sender: Any?) { window?.makeFirstResponder(posts.text) }

    @objc func previousThread(_ sender: Any?) { Task.immediate { await model.go(-1) } }

    @objc func nextThread(_ sender: Any?) { Task.immediate { await model.go(1) } }

    @objc func previousTab(_ sender: Any?) { Task.immediate { await model.selectAdjacentTab(-1) } }

    @objc func nextTab(_ sender: Any?) { Task.immediate { await model.selectAdjacentTab(1) } }

    @objc func newTab(_ sender: Any?) { model.newTab() }

    @objc func nextPost(_ sender: Any?) { selectPost(1) }

    @objc func previousPost(_ sender: Any?) { selectPost(-1) }

    // 続けて Return で参照先を出せるように、レスの列へ移る
    private func selectPost(_ step: Int) {
        guard posts.canFollow else { return }
        focusPosts(nil)
        posts.selectAdjacent(step)
    }

    @objc func jumpToNewPost(_ sender: Any?) { posts.jumpToFirstUnread() }

    @objc func replyToSelectedPost(_ sender: Any?) {
        if let number = posts.replyTarget { posts.reply(to: number) }
    }

    @objc func pageForward(_ sender: Any?) { posts.page(1) }

    @objc func pageBackward(_ sender: Any?) { posts.page(-1) }

    // レスの列の外にいるときの ⌘↑ ⌘↓
    override func moveToBeginningOfDocument(_ sender: Any?) { posts.jumpToStart() }

    override func moveToEndOfDocument(_ sender: Any?) { posts.jumpToEnd() }

    @objc func searchThreads(_ sender: Any?) {
        window?.toolbar?.items.compactMap { $0 as? NSSearchToolbarItem }.first?.beginSearchInteraction()
        // 欄が開き切る前にほかの view が隠れると AppKit が入力先を外すので、その場で開く
        window?.layoutIfNeeded()
    }

    @objc func findInThread(_ sender: Any?) { posts.find.open() }

    @objc func findNext(_ sender: Any?) { posts.find.step(1) }

    @objc func findPrevious(_ sender: Any?) { posts.find.step(-1) }

    @objc func searchAllThreads(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        presentSearch(window, titleSearch)
        titleSearch.makeFirstResponder(titleSearch.field)
    }

    @objc func refresh(_ sender: Any?) {
        let responder = window?.firstResponder
        let inList = responder === sidebar.outline || responder === threadList.table
        // 追いかけていなければ、下に並べた分をツリーの中へ戻してから取る
        if !inList, !posts.isFollowing { posts.untail() }
        Task.immediate { await model.refresh(list: inList) }
    }

    // MARK: - メニュー

    @objc func selectThreadListPosition(_ sender: NSMenuItem) {
        preferences.threadListPosition = Self.positions[sender.tag].0
    }

    @objc func sortThreads(_ sender: NSMenuItem) {
        preferences.threadSort = Self.sorts[sender.tag].0
    }

    @objc func sortDirection(_ sender: NSMenuItem) {
        preferences.threadAscending = sender.tag == 1
    }

    @objc func toggleFavorite(_ sender: Any?) {
        if case .board(let board) = model.selection { model.toggleFavorite(board) }
    }

    @objc func selectMode(_ sender: NSToolbarItemGroup) {
        preferences.showsTree = sender.selectedIndex == 1
    }

    @objc func toggleTree(_ sender: Any?) {
        preferences.showsTree.toggle()
    }

    @objc func toggleAutoRefresh(_ sender: Any?) {
        preferences.autoRefresh.toggle()
        updateToggles()
    }

    @objc func toggleAutoScroll(_ sender: Any?) {
        if posts.isFollowing {
            posts.stopFollowing()
            posts.untail()
        } else {
            posts.follow()
        }
        updateToggles()
    }

    @objc func openCompose(_ sender: Any?) {
        posts.openCompose()
    }

    private var canOpenNewThread: Bool {
        if case .board = model.selection { window?.attachedSheet == nil } else { false }
    }

    @objc func openNewThread(_ sender: Any?) {
        guard case .board(let board) = model.selection, newThread == nil, let window else { return }
        let sheet = NewThreadSheet(model: model, board: board)
        sheet.onClose = { [weak self] in self?.newThread = nil }
        newThread = sheet
        presentSheet(window, sheet)
    }

    @objc func submitPost(_ sender: Any?) {
        posts.composer.submit()
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == Item.newThread { return canOpenNewThread }
        return item.itemIdentifier != Item.compose || model.thread != nil
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(focusBoards(_:)), #selector(focusThreads(_:)), #selector(searchThreads(_:)),
             #selector(searchBoards(_:)):
            return canNavigate
        case #selector(focusPosts(_:)), #selector(nextPost(_:)), #selector(previousPost(_:)),
             #selector(pageForward(_:)), #selector(pageBackward(_:)),
             #selector(moveToBeginningOfDocument(_:)), #selector(moveToEndOfDocument(_:)),
             #selector(findInThread(_:)), #selector(findNext(_:)), #selector(findPrevious(_:)):
            return canNavigate && posts.canFollow
        case #selector(jumpToNewPost(_:)): return canNavigate && posts.hasNewPosts
        case #selector(replyToSelectedPost(_:)): return canNavigate && posts.canReply && posts.replyTarget != nil
        case #selector(previousThread(_:)): return canNavigate && model.canGo(-1)
        case #selector(nextThread(_:)): return canNavigate && model.canGo(1)
        case #selector(refresh(_:)), #selector(searchAllThreads(_:)): return window?.attachedSheet == nil
        case #selector(previousTab(_:)), #selector(nextTab(_:)): return canNavigate && model.tabs.count > 1
        case #selector(newTab(_:)): return canNavigate && !model.tabs.isEmpty
        default: break
        }
        if item.action == #selector(toggleBoards(_:)) {
            item.title = (split.splitViewItems[0].isCollapsed ? "板一覧を表示" : "板一覧を隠す") + preferences.suffix(.toggleBoards)
        }
        if item.action == #selector(selectThreadListPosition(_:)) {
            item.state = preferences.threadListPosition == Self.positions[item.tag].0 ? .on : .off
        }
        if item.action == #selector(openCompose(_:)) { return model.thread != nil }
        if item.action == #selector(openNewThread(_:)) { return canOpenNewThread }
        if item.action == #selector(toggleTree(_:)) { item.state = preferences.showsTree ? .on : .off }
        if item.action == #selector(toggleAutoRefresh(_:)) { item.state = preferences.autoRefresh ? .on : .off }
        if item.action == #selector(toggleAutoScroll(_:)) {
            item.state = posts.isFollowing ? .on : .off
            return posts.canFollow
        }
        if item.action == #selector(submitPost(_:)) {
            return posts.isComposeOpen && window?.attachedSheet == nil && posts.composer.canSend
        }
        if item.action == #selector(sortThreads(_:)) {
            item.state = preferences.threadSort == Self.sorts[item.tag].0 ? .on : .off
        }
        if item.action == #selector(sortDirection(_:)) {
            item.title = Self.directions(preferences.threadSort)[item.tag]
            item.state = preferences.threadAscending == (item.tag == 1) ? .on : .off
        }
        if item.action == #selector(toggleFavorite(_:)) {
            guard case .board(let board) = model.selection else {
                item.title = "お気に入りに追加" + preferences.suffix(.favorite)
                return false
            }
            let isFavorite = model.favorites.contains { $0.directory == board.directory }
            item.title = (isFavorite ? "お気に入りから外す" : "お気に入りに追加") + preferences.suffix(.favorite)
        }
        return true
    }
}
