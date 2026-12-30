import AppKit
import ItamaeCore
import Observation

/// 単独のキーは、表の文字入力での行選びより先に受ける
private final class MainWindow: NSWindow {
    var handleKey: (NSEvent) -> Bool = { _ in false }

    /// タブを閉じたら true
    var closeTab: () -> Bool = { false }

    // `⌘W` はメニューから来る。ウインドウの閉じるボタンは、タブがあってもウインドウを閉じる
    override func performClose(_ sender: Any?) {
        if sender is NSMenuItem, closeTab() { return }
        super.performClose(sender)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleKey(event) { return }
        super.sendEvent(event)
    }
}

final class MainWindowController: NSWindowController, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation,
    NSToolbarItemValidation {
    private enum Item {
        static let sort = NSToolbarItem.Identifier("sort")
        static let search = NSToolbarItem.Identifier("search")
        static let searchAll = NSToolbarItem.Identifier("searchAll")
        static let posts = NSToolbarItem.Identifier("postsSeparator")
        static let progress = NSToolbarItem.Identifier("progress")
        static let compose = NSToolbarItem.Identifier("compose")
        static let mode = NSToolbarItem.Identifier("mode")
        static let autoRefresh = NSToolbarItem.Identifier("autoRefresh")
        static let autoScroll = NSToolbarItem.Identifier("autoScroll")
        static let newThread = NSToolbarItem.Identifier("newThread")
    }

    static let sorts: [(ThreadSort, String)] = [(.momentum, "勢い順"), (.number, "板の順"), (.count, "レス数順")]

    static let positions: [(Preferences.ThreadListPosition, String)] = [(.left, "左"), (.top, "上"), (.right, "右"), (.bottom, "下")]

    /// 添字 0 が降順、1 が昇順
    static func directions(_ sort: ThreadSort) -> [String] {
        sort == .number ? ["降順（板の上から）", "昇順（板の下から）"] : ["降順（多い順）", "昇順（少ない順）"]
    }

    private let model: AppModel
    private let preferences: Preferences
    private let split = NSSplitViewController()
    private var boardsObservation: NSKeyValueObservation?
    private var boardsHadFocus = false
    let sidebar: SidebarViewController
    let threadList: ThreadListViewController
    let posts: PostsViewController
    private(set) var newThread: NewThreadSheet?
    var presentSearch: (NSWindow, NSWindow) -> Void = { $0.beginSheet($1) }
    let titleSearch: TitleSearchSheet
    var presentSheet: (NSWindow, NewThreadSheet) -> Void = { $0.beginSheet($1) }
    private let content: ContentSplitViewController
    private let progress = NSToolbarItem(itemIdentifier: Item.progress)
    // 並べ方で出し入れするので、打った言葉が残るように1つを使い回す
    private let search = NSSearchToolbarItem(itemIdentifier: Item.search)
    private let autoRefresh, listRefresh: AutoRefresh
    private let refreshButton = NSButton()
    private let followButton = NSButton()
    private let mode = NSToolbarItemGroup(itemIdentifier: Item.mode, titles: ["番号順", "ツリー"], selectionMode: .selectOne,
                                          labels: ["番号順", "ツリー"], target: nil, action: nil)

    init(model: AppModel, preferences: Preferences, defaults: UserDefaults = .standard,
         searchTransport: any HTTPTransport = URLSessionTransport(
             session: URLSession(configuration: TitleSearchSheet.configuration()))) {
        self.model = model
        self.preferences = preferences
        sidebar = SidebarViewController(model: model, defaults: defaults)
        threadList = ThreadListViewController(model: model, preferences: preferences)
        posts = PostsViewController(model: model, preferences: preferences)
        autoRefresh = AutoRefresh(model: model, preferences: preferences, now: { Date() })
        listRefresh = AutoRefresh(model: model, preferences: preferences, now: { Date() }, list: true)
        titleSearch = TitleSearchSheet(search: TitleSearch(transport: searchTransport, version: AppInfo.version))

        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 170
        content = ContentSplitViewController(threads: threadList, posts: posts, defaults: defaults)
        split.splitViewItems = [sidebarItem, NSSplitViewItem(viewController: content)]
        // 前の版は 3 つの列をまとめて保存していた
        // 各列は "x, y, 幅, 高さ, 隠れているか, …"
        let old = (UserDefaults.standard.stringArray(forKey: "NSSplitView Subview Frames MainSplit") ?? [])
            .map { $0.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } }

        let window = MainWindow(contentViewController: split)
        window.title = "いたまえ"
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        // contentViewController を入れるとウインドウが縮むので、大きさはその後で指定する
        window.setContentSize(NSSize(width: 1140, height: 720))
        window.center()
        // 見本の幅を初期値にする。保存された幅があれば、名前を付けた時点でそちらになる
        window.layoutIfNeeded()
        split.splitView.setPosition(190, ofDividerAt: 0)
        split.splitView.autosaveName = "MainSplit"
        window.setFrameAutosaveName("Main")
        if old.count == 3, old.allSatisfy({ $0.count > 4 }) {
            if let width = Double(old[0][2]), width >= sidebarItem.minimumThickness {
                split.splitView.setPosition(width, ofDividerAt: 0)
            }
            if old[0][4] == "YES" { sidebarItem.isCollapsed = true }
            if let width = Double(old[1][2]) { content.inherit(width: width) }
        }
        super.init(window: window)

        window.delegate = self
        // メニューでもボタンでも仕切りのドラッグでも、隠れた板一覧に入力先を残さない。
        // 隠した後では AppKit が入力先をウインドウに戻しているので、変わる前に見ておく
        boardsObservation = sidebarItem.observe(\.isCollapsed, options: [.prior, .initial]) { [weak self] _, change in
            let isPrior = change.isPrior
            MainActor.assumeIsolated {
                guard let self else { return }
                if isPrior {
                    // 検索欄にいるときの入力先は欄の中の文字入力で、これも板一覧の下にある
                    self.boardsHadFocus =
                        (self.window?.firstResponder as? NSView)?.isDescendant(of: self.sidebar.view) == true
                } else {
                    let isHidden = self.split.splitViewItems[0].isCollapsed
                    self.threadList.isBoardsHidden = isHidden
                    if isHidden, self.boardsHadFocus { self.focusThreads(nil) }
                }
            }
        }
        // 指定しないと板の検索欄が最初の入力先になり、単独のキーが文字になる
        window.initialFirstResponder = sidebar.outline
        titleSearch.onOpen = { [weak self] link in
            Task.immediate { await model.open(link) }
            self?.focusPosts(nil)
        }
        window.handleKey = { [weak self] in self?.handleKey($0) ?? false }
        window.closeTab = { [weak model] in
            guard let model, model.tabs.count > 1 else { return false }
            Task.immediate { await model.closeTab(model.tabIndex) }
            return true
        }
        autoRefresh.isWindowVisible = { [weak window] in window?.occlusionState.contains(.visible) == true }
        listRefresh.isWindowVisible = autoRefresh.isWindowVisible
        posts.isWindowVisible = autoRefresh.isWindowVisible
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(screensDidSleep),
                              name: NSWorkspace.screensDidSleepNotification, object: nil)
        workspace.addObserver(self, selector: #selector(screensDidWake),
                              name: NSWorkspace.screensDidWakeNotification, object: nil)

        for (button, symbol, label, action) in [
            (refreshButton, "arrow.triangle.2.circlepath", "自動更新", #selector(toggleAutoRefresh(_:))),
            (followButton, "arrow.down.to.line", "自動スクロール", #selector(toggleAutoScroll(_:))),
        ] {
            button.setButtonType(.pushOnPushOff)
            button.bezelStyle = .toolbar
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
            button.imagePosition = .imageOnly
            button.setAccessibilityLabel(label)
            button.target = self
            button.action = action
        }
        updateToggles()
        posts.onFollowChange = { [weak self] in self?.updateToggles() }
        Task { [weak self, preferences] in
            for await _ in Observations({ preferences.autoRefresh }) {
                guard let self else { return }
                updateToggles()
            }
        }

        search.searchField.placeholderString = "スレを検索"
        search.searchField.sendsSearchStringImmediately = true
        search.searchField.target = self
        search.searchField.action = #selector(filterThreads(_:))
        search.preferredWidthForSearchField = 220
        Task { [weak self, preferences] in
            for await position in Observations({ preferences.threadListPosition }) {
                guard let self else { return }
                arrange(position)
            }
        }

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

        // 同じ名前のツールバーは、項目の出し入れがほかのウインドウにも及ぶ
        let toolbar = NSToolbar(identifier: "Main-\(UUID().uuidString)")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar
        window.toolbarStyle = .unified
        // ツールバーで上の安全域が決まってから置く。先に置くと、上下の境目がその分ずれる
        window.layoutIfNeeded()
        content.arrange(preferences.threadListPosition)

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
        Task.immediate { await model.restoreTabs() }
        if let first = model.favorites.first {
            Task.immediate { await model.select(.board(first)) }
        }
    }

    /// 書き込めなかった内容を画面に出す。スレ立てはシートが開いたままなので、ここですることはない
    func reveal(_ unsent: AppModel.Unsent) {
        guard case .post(let id, let host) = unsent else { return }
        Task.immediate {
            if let index = model.tabs.firstIndex(where: { $0.id == id }) {
                await model.selectTab(index)
            } else {
                await model.open(id, host: host, newTab: true)
            }
        }
        // タブが上限で開けなければ、ほかのスレの欄は開かない
        if model.thread?.id == id { posts.openCompose() }
    }

    // MARK: - 画面に収める

    // 全画面に入る途中と出る途中は styleMask だけでは分からない
    private var isFullScreen = false

    func windowWillEnterFullScreen(_ notification: Notification) { isFullScreen = true }
    func windowDidExitFullScreen(_ notification: Notification) { isFullScreen = false }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { isFullScreen = false }

    // 並べ方を変えたり板一覧を出したりすると、分割の最小の大きさまで窓が広がる。
    // レイアウトの途中で呼ばれるので、大きさは変えず位置だけを動かす
    func windowDidResize(_ notification: Notification) {
        guard let window, !window.inLiveResize, !isFullScreen, !window.styleMask.contains(.fullScreen),
              let visible = window.screen?.visibleFrame else { return }
        let frame = window.frame
        let origin = NSPoint(x: max(visible.minX, min(frame.minX, visible.maxX - frame.width)),
                             y: max(visible.minY, min(frame.minY, visible.maxY - frame.height)))
        if origin != frame.origin { window.setFrameOrigin(origin) }
    }

    // MARK: - 見えているか

    func windowDidChangeOcclusionState(_ notification: Notification) {
        autoRefresh.schedule()
        listRefresh.schedule()
        posts.scheduleRead()
    }

    @objc private func screensDidSleep() { (autoRefresh.screensAsleep, listRefresh.screensAsleep) = (true, true) }

    @objc private func screensDidWake() { (autoRefresh.screensAsleep, listRefresh.screensAsleep) = (false, false) }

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

    private func arrange(_ position: Preferences.ThreadListPosition) {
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
            item.toolTip = "スレを立てる（⇧⌘N）"
            item.image = NSImage(systemSymbolName: "plus.bubble", accessibilityDescription: "スレを立てる")
            item.isBordered = true
            item.target = self
            item.action = #selector(openNewThread(_:))
            return item
        case Item.searchAll:
            let item = NSToolbarItem(itemIdentifier: identifier)
            item.label = "全板のスレタイ検索"
            item.toolTip = "全板のスレタイ検索（⇧⌘F）"
            item.image = NSImage(systemSymbolName: "text.magnifyingglass", accessibilityDescription: "全板のスレタイ検索")
            item.isBordered = true
            item.target = self
            item.action = #selector(searchAllThreads(_:))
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

    // MARK: - 移動

    private var canNavigate: Bool { window?.attachedSheet == nil && posts.viewer == nil }

    // 入力欄や検索欄、ボタンにいるときは渡さない
    private func handleKey(_ event: NSEvent) -> Bool {
        // `⌃Tab` は、メニューより先にキー操作の移動に取られることがある
        if event.keyCode == 48, canNavigate, event.modifierFlags.intersection([.command, .option, .control]) == .control {
            if event.modifierFlags.contains(.shift) { previousTab(nil) } else { nextTab(nil) }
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
            switch shift ? nil : event.charactersIgnoringModifiers?.lowercased() {
            case "j": nextPost(nil)
            case "k": previousPost(nil)
            case "n": jumpToNewPost(nil)
            case "r": replyToSelectedPost(nil)
            default: return false
            }
        }
        return true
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

    @objc private func sortThreads(_ sender: NSMenuItem) {
        preferences.threadSort = Self.sorts[sender.tag].0
    }

    @objc private func sortDirection(_ sender: NSMenuItem) {
        preferences.threadAscending = sender.tag == 1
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

    // オンは押し込んだ形と強調の色の両方で見せる
    private func updateToggles() {
        for (button, isOn) in [(refreshButton, preferences.autoRefresh), (followButton, posts.isFollowing)] {
            button.state = isOn ? .on : .off
            button.contentTintColor = isOn ? .controlAccentColor : nil
        }
        followButton.isEnabled = posts.canFollow
        refreshButton.toolTip = "スレとスレ一覧の自動更新（⇧⌘R）"
        followButton.toolTip = "自動スクロール（⇧⌘L）"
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
            item.title = split.splitViewItems[0].isCollapsed ? "板一覧を表示" : "板一覧を隠す"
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
                item.title = "お気に入りに追加"
                return false
            }
            let isFavorite = model.favorites.contains { $0.directory == board.directory }
            item.title = isFavorite ? "お気に入りから外す" : "お気に入りに追加"
        }
        return true
    }
}
