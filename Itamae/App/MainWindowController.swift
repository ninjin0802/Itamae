import AppKit
import ItamaeCore
import Observation

final class MainWindowController: NSWindowController, NSToolbarDelegate, NSMenuItemValidation, NSToolbarItemValidation {
    private enum Item {
        static let sort = NSToolbarItem.Identifier("sort")
        static let search = NSToolbarItem.Identifier("search")
        static let posts = NSToolbarItem.Identifier("postsSeparator")
        static let progress = NSToolbarItem.Identifier("progress")
        static let compose = NSToolbarItem.Identifier("compose")
        static let mode = NSToolbarItem.Identifier("mode")
        static let newThread = NSToolbarItem.Identifier("newThread")
    }

    private static let sorts: [(ThreadSort, String)] = [(.momentum, "勢い順"), (.number, "板の順"), (.count, "レス数順")]

    private let model: AppModel
    private let preferences: Preferences
    private let split = NSSplitViewController()
    let sidebar: SidebarViewController
    let threadList: ThreadListViewController
    let posts: PostsViewController
    private(set) var newThread: NewThreadSheet?
    var presentSheet: (NSWindow, NewThreadSheet) -> Void = { $0.beginSheet($1) }
    private let progress = NSToolbarItem(itemIdentifier: Item.progress)
    private let mode = NSToolbarItemGroup(itemIdentifier: Item.mode, titles: ["番号順", "ツリー"], selectionMode: .selectOne,
                                          labels: ["番号順", "ツリー"], target: nil, action: nil)

    init(model: AppModel, preferences: Preferences, defaults: UserDefaults = .standard) {
        self.model = model
        self.preferences = preferences
        sidebar = SidebarViewController(model: model, defaults: defaults)
        threadList = ThreadListViewController(model: model, preferences: preferences)
        posts = PostsViewController(model: model, preferences: preferences)

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 170
        let threadsItem = NSSplitViewItem(contentListWithViewController: threadList)
        threadsItem.minimumThickness = 260
        let postsItem = NSSplitViewItem(viewController: posts)
        postsItem.minimumThickness = 380
        split.splitViewItems = [sidebarItem, threadsItem, postsItem]

        let window = NSWindow(contentViewController: split)
        window.title = "いたまえ"
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        // contentViewController を入れるとウインドウが縮むので、大きさはその後で指定する
        window.setContentSize(NSSize(width: 1140, height: 720))
        window.center()
        // 見本の幅を初期値にする。保存された幅があれば、名前を付けた時点でそちらになる
        window.layoutIfNeeded()
        split.splitView.setPosition(190, ofDividerAt: 0)
        split.splitView.setPosition(500, ofDividerAt: 1)
        split.splitView.autosaveName = "MainSplit"
        window.setFrameAutosaveName("Main")
        super.init(window: window)

        mode.label = "表示の順"
        mode.target = self
        mode.action = #selector(selectMode(_:))
        Task { [weak self, preferences] in
            for await showsTree in Observations({ preferences.showsTree }) {
                guard let self else { return }
                mode.selectedIndex = showsTree ? 1 : 0
            }
        }
        // 最初の観測を待たずに、覚えている側を選んでおく
        mode.selectedIndex = preferences.showsTree ? 1 : 0

        let toolbar = NSToolbar(identifier: "Main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified

        progress.label = "読み込み中"
        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.startAnimation(nil)
        spinner.setAccessibilityLabel("読み込み中")
        progress.view = spinner
        progress.isBordered = false
        progress.isHidden = true
        Task { [weak self, model] in
            for await isLoading in Observations({ model.isLoading }) {
                guard let self else { return }
                progress.isHidden = !isLoading
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    /// 保存済みの内容を先に出し、お気に入りがあれば先頭の板を選ぶ
    func start() {
        Task.immediate { await model.start() }
        if let first = model.favorites.first {
            Task.immediate { await model.select(.board(first)) }
        }
    }

    // MARK: - ツールバー

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.sidebarTrackingSeparator, Item.sort, Item.newThread, Item.search, Item.posts, .flexibleSpace, Item.progress, Item.mode, Item.compose]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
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
            item.menu = menu
            return item
        case Item.newThread:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "スレを立てる"
            item.toolTip = "スレを立てる（⇧⌘N）"
            item.image = NSImage(systemSymbolName: "plus.bubble", accessibilityDescription: "スレを立てる")
            item.isBordered = true
            item.target = self
            item.action = #selector(openNewThread(_:))
            return item
        case Item.search:
            let item = NSSearchToolbarItem(itemIdentifier: identifier)
            item.searchField.placeholderString = "スレを検索"
            item.searchField.sendsSearchStringImmediately = true
            item.searchField.target = self
            item.searchField.action = #selector(filterThreads(_:))
            item.preferredWidthForSearchField = 220
            return item
        case Item.posts:
            return NSTrackingSeparatorToolbarItem(identifier: identifier, splitView: split.splitView, dividerIndex: 1)
        case Item.progress:
            return progress
        case Item.mode:
            return mode
        case Item.compose:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "書き込む"
            item.toolTip = "書き込む（⌘N）"
            item.image = NSImage(systemSymbolName: "square.and.pencil", accessibilityDescription: "書き込む")
            item.isBordered = true
            item.target = self
            item.action = #selector(toggleCompose(_:))
            return item
        default:
            return nil
        }
    }

    // 入力のたびと、×で消したときに呼ばれる
    @objc private func filterThreads(_ sender: NSSearchField) {
        model.filter = sender.stringValue
    }

    // MARK: - メニュー

    @objc private func sortThreads(_ sender: NSMenuItem) {
        preferences.threadSort = Self.sorts[sender.tag].0
    }

    @objc func toggleFavorite(_ sender: Any?) {
        if case .board(let board) = model.selection { model.toggleFavorite(board) }
    }

    @objc private func selectMode(_ sender: NSToolbarItemGroup) {
        preferences.showsTree = sender.selectedIndex == 1
    }

    @objc func toggleTree(_ sender: Any?) {
        preferences.showsTree.toggle()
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

    @objc private func toggleCompose(_ sender: Any?) {
        if posts.isComposeOpen { posts.closeCompose() } else { posts.openCompose() }
    }

    @objc func submitPost(_ sender: Any?) {
        posts.composer.submit()
    }

    func validateToolbarItem(_ item: NSToolbarItem) -> Bool {
        if item.itemIdentifier == Item.newThread { return canOpenNewThread }
        return item.itemIdentifier != Item.compose || model.thread != nil
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(openCompose(_:)) { return model.thread != nil }
        if item.action == #selector(openNewThread(_:)) { return canOpenNewThread }
        if item.action == #selector(toggleTree(_:)) { item.state = preferences.showsTree ? .on : .off }
        if item.action == #selector(submitPost(_:)) {
            return posts.isComposeOpen && window?.attachedSheet == nil && posts.composer.canSend
        }
        if item.action == #selector(sortThreads(_:)) {
            item.state = preferences.threadSort == Self.sorts[item.tag].0 ? .on : .off
        }
        if item.action == #selector(toggleFavorite(_:)) {
            guard case .board(let board) = model.selection else {
                item.title = "お気に入りに追加"
                return false
            }
            let isFavorite = model.favorites.contains { $0.directory == board.directory }
            item.title = isFavorite ? "お気に入りから外す" : "お気に入りに追加"
        }
        return true
    }
}
