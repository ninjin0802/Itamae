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
    enum Item {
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

    let model: AppModel
    let preferences: Preferences
    let split = NSSplitViewController()
    private var boardsObservation: NSKeyValueObservation?
    private var boardsHadFocus = false
    let sidebar: SidebarViewController
    let threadList: ThreadListViewController
    let posts: PostsViewController
    var newThread: NewThreadSheet?
    /// キーを書き込むメニュー。テストは自分のものに差し替える
    var mainMenu = NSApp.mainMenu
    var presentSearch: (NSWindow, NSWindow) -> Void = { $0.beginSheet($1) }
    let titleSearch: TitleSearchSheet
    var presentSheet: (NSWindow, NewThreadSheet) -> Void = { $0.beginSheet($1) }
    let content: ContentSplitViewController
    let progress = NSToolbarItem(itemIdentifier: Item.progress)
    // 並べ方で出し入れするので、打った言葉が残るように1つを使い回す
    let search = NSSearchToolbarItem(itemIdentifier: Item.search)
    private let autoRefresh, listRefresh: AutoRefresh
    let refreshButton = NSButton()
    let followButton = NSButton()
    let mode = NSToolbarItemGroup(itemIdentifier: Item.mode, titles: ["番号順", "ツリー"], selectionMode: .selectOne,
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

        applyShortcuts()
        Task { [weak self, preferences] in
            for await _ in Observations({ preferences.shortcutOverrides }) {
                guard let self else { return }
                applyShortcuts()
            }
        }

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
}
