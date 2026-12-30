import AppKit
import ItamaeCore
import Testing
@testable import Itamae

typealias ArrangedPosition = Preferences.ThreadListPosition
private typealias Position = Preferences.ThreadListPosition

private extension Main {
    var window: NSWindow { controller.window! }
    var outer: NSSplitViewController { window.contentViewController as! NSSplitViewController }
    var content: ContentSplitViewController { outer.splitViewItems[1].viewController as! ContentSplitViewController }
    var composer: ComposeViewController { posts.composer }
    var toolbar: [String] { window.toolbar!.items.map(\.itemIdentifier.rawValue) }

    /// ウインドウの座標（下が 0）
    func frame(_ controller: NSViewController) -> NSRect { controller.view.convert(controller.view.bounds, to: nil) }

    func place(_ position: Position) async throws {
        preferences.threadListPosition = position
        try await wait { content.position == position }
        window.layoutIfNeeded()
    }

    func thickness(_ position: Position) -> CGFloat {
        let frame = frame(controller.threadList)
        return position == .left || position == .right ? frame.width : frame.height
    }

    func entry(_ title: String) throws -> NSMenuItem {
        let menu = try #require(NSApp.mainMenu?.item(withTitle: "表示")?.submenu?.item(withTitle: "スレ一覧の位置")?.submenu)
        return try #require(menu.item(withTitle: title))
    }

    func loadBoard(_ count: Int) async {
        let lines = (0..<count).map { "\(1_700_000_001 + $0).dat<>スレ\($0) (5)\n" }.joined()
        await transport.set("https://\(host)/soft/subject.txt", lines)
        await model.select(.board(Board(name: "板", host: host, directory: "soft")))
    }
}

extension Main {
    private var outerSplit: NSSplitView { (controller.window!.contentViewController as! NSSplitViewController).splitView }

    /// 板一覧の列の幅。macOS 26 では中のビューが列より内側に置かれ、前の版が保存したのも列の幅
    var sideColumn: CGFloat { outerSplit.arrangedSubviews[0].frame.width }
    var side: String { "列=\(sideColumn) 中=\(controller.sidebar.view.frame)" }
}

extension ToolbarTests {
    @Test func スレ一覧は左上右下に置けレスはその反対側になる() async throws {
        let m = Main(); defer { m.clean() }
        #expect(m.preferences.threadListPosition == .left)
        let thread = ["sort", "newThread", "searchAll", "search"]
        let post = ["NSToolbarFlexibleSpaceItem", "progress", "autoRefresh", "autoScroll", "mode", "compose"]
        let head = ["NSToolbarToggleSidebarItem", "NSToolbarSidebarTrackingSeparatorItemIdentifier"]
        // 一度ずつではなく戻りも見て、ツールバーの組み直しを確かめる
        for (position, title) in [(Position.left, "左"), (.top, "上"), (.right, "右"), (.bottom, "下"), (.right, "右"),
                                  (.left, "左")] {
            let entry = try m.entry(title)
            NSApp.sendAction(try #require(entry.action), to: m.controller, from: entry)
            try await m.wait { m.content.position == position }
            m.window.layoutIfNeeded()
            #expect(m.preferences.threadListPosition == position)
            #expect(m.controller.validateMenuItem(entry) && entry.state == .on)
            let other = try m.entry(title == "左" ? "右" : "左")
            #expect(m.controller.validateMenuItem(other) && other.state == .off)

            let side = m.frame(m.controller.sidebar), threads = m.frame(m.controller.threadList), posts = m.frame(m.posts)
            #expect(m.sideColumn >= 170 && threads.minX >= side.maxX - 1 && posts.minX >= side.maxX - 1, "\(position) \(m.side)")
            switch position {
            case .left: #expect(threads.maxX <= posts.minX + 1 && threads.height == posts.height, "\(threads) \(posts)")
            case .right: #expect(posts.maxX <= threads.minX + 1 && threads.height == posts.height, "\(threads) \(posts)")
            case .top: #expect(threads.minY >= posts.maxY - 1 && threads.width == posts.width, "\(threads) \(posts)")
            case .bottom: #expect(posts.minY >= threads.maxY - 1 && threads.width == posts.width, "\(threads) \(posts)")
            }
            // VoiceOver は並んでいる順に読む
            #expect(m.content.splitViewItems.first?.viewController === (position == .left || position == .top
                                                                        ? m.controller.threadList : m.posts))
            #expect(m.toolbar == head + (position == .left ? thread + ["postsSeparator"] + post
                                         : position == .right ? post + ["postsSeparator"] + thread : thread + post),
                    "\(position) \(m.toolbar)")
        }
    }

    @Test func 並べ方を変えても読んでいる所と下書きと変換中の文字と入力先を失わない() async throws {
        let m = Main(); defer { m.clean() }
        await m.loadBoard(60)
        try await m.open(200)
        try await m.wait { m.controller.threadList.rows.count == 60 }
        await m.transport.set(datURL(viewB), dat(2))
        await m.model.open(viewB, host: host, newTab: true)
        await m.model.selectTab(0)
        try await m.wait { m.posts.ranges.count == 200 }
        m.window.layoutIfNeeded()
        m.scroll(to: m.posts.top(of: 80)!)
        let table = m.controller.threadList.table
        table.scrollRowToVisible(40)
        // ツールバーの下に隠れない最初の行
        func firstRow() -> Int {
            let clip = table.enclosingScrollView!.contentView
            return table.row(at: NSPoint(x: 1, y: clip.bounds.minY + clip.contentInsets.top + 1))
        }
        m.window.layoutIfNeeded()
        let topRow = firstRow()
        #expect(topRow > 0)
        let search = try #require(try m.item("search") as? NSSearchToolbarItem)
        search.searchField.stringValue = "スレ"
        m.model.filter = "スレ"
        m.posts.openCompose()
        m.composer.body.insertText("下書き", replacementRange: NSRange(location: 0, length: 0))
        m.composer.body.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0),
                                      replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(m.composer.body.hasMarkedText() && m.window.firstResponder === m.composer.body)
        let tabs = m.model.tabs.map(\.id), selection = m.model.selection
        for position in [Position.top, .right, .bottom, .left] {
            try await m.place(position)
            #expect(m.composer.body.hasMarkedText() && m.composer.body.string == "下書きへんかん", "\(position)")
            #expect(m.window.firstResponder === m.composer.body && m.posts.isComposeOpen)
            #expect(m.model.tabs.map(\.id) == tabs && m.model.tabIndex == 0 && m.model.selection == selection)
            #expect(m.model.thread?.id == viewA && m.model.filter == "スレ" && m.preferences.autoRefresh)
            #expect((try m.item("search") as? NSSearchToolbarItem)?.searchField.stringValue == "スレ")
            #expect(abs(m.posts.top(of: 80)! - m.y) < 40, "\(position) \(m.posts.top(of: 80)! - m.y)")
            #expect(firstRow() == topRow, "\(position) \(firstRow()) \(topRow)")
        }
        // 入力先がスレ一覧のときも保つ
        #expect(m.window.makeFirstResponder(table))
        try await m.place(.top)
        #expect(m.window.firstResponder === table)
    }

    @Test func 追いかけていれば並べ方を変えても末尾のまま() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(200)
        m.controller.toggleAutoScroll(nil)
        for position in [Position.top, .right, .bottom, .left] {
            try await m.place(position)
            try await Task.sleep(for: .milliseconds(200))
            #expect(m.posts.isFollowing && abs(m.y - m.bottom) < 1, "\(position) \(m.posts.isFollowing) \(m.y) \(m.bottom)")
            try await m.wait { m.posts.isFollowing && abs(m.y - m.bottom) < 1 }
        }
    }

    @Test func 境目は左右と上下で別に覚え板一覧の幅と開閉は変えない() async throws {
        let m = Main(); defer { m.clean() }
        let defaults = UserDefaults(suiteName: m.suite)!
        m.window.layoutIfNeeded()
        let side = m.sideColumn
        m.content.splitView.setPosition(340, ofDividerAt: 0)
        m.window.layoutIfNeeded()
        let width = m.thickness(.left)
        try await m.place(.top)
        m.content.splitView.setPosition(230, ofDividerAt: 0)
        m.window.layoutIfNeeded()
        let height = m.thickness(.top)
        #expect(width != height)
        for (position, size) in [(Position.right, width), (.bottom, height), (.left, width), (.top, height)] {
            try await m.place(position)
            #expect(abs(m.thickness(position) - size) < 1, "\(position) \(m.thickness(position)) \(size)")
            #expect(m.sideColumn == side, "\(position) \(m.side)")
        }
        m.controller.toggleBoards(nil)
        m.outer.splitViewItems[0].isCollapsed = true
        for position in Position.allCases {
            try await m.place(position)
            #expect(m.outer.splitViewItems[0].isCollapsed, "\(position)")
            #expect(m.frame(m.controller.threadList).width > 0 && m.frame(m.posts).width > 0)
        }
        // 作り直した窓
        try await m.place(.top)
        let again = MainWindowController(model: m.model, preferences: m.preferences, defaults: defaults,
                                         searchTransport: m.transport)
        defer { again.window?.contentViewController = nil }
        again.window?.layoutIfNeeded()
        #expect(abs(again.threadList.view.frame.height - height) < 1, "\(again.threadList.view.frame.height) \(height) \(defaults.double(forKey: "ThreadListHeight")) \(again.window!.frame) \(m.window.frame)")
    }

    @Test func 初期設定に戻すと左になる() async throws {
        let m = Main(); defer { m.clean() }
        try await m.place(.bottom)
        #expect(Preferences(defaults: UserDefaults(suiteName: m.suite)!).threadListPosition == .bottom)
        m.preferences.reset()
        try await m.wait { m.content.position == .left }
    }

    @Test func 設定画面でも選べる() async throws {
        let m = Main(); defer { m.clean() }
        let settings = SettingsWindowController(model: m.model, preferences: m.preferences, cookies: HTTPCookieStorage())
        #expect(settings.position.itemTitles == ["左", "上", "右", "下"] && settings.position.indexOfSelectedItem == 0)
        settings.position.selectItem(at: 3)
        NSApp.sendAction(try #require(settings.position.action), to: settings.position.target, from: settings.position)
        try await m.wait { m.content.position == .bottom }
        m.preferences.threadListPosition = .top
        try await m.wait { settings.position.indexOfSelectedItem == 1 }
    }

    // 前の版は板一覧、スレ一覧、レスの 3 つを 1 つの分割に保存していた
    @Test func 前の版で保存した幅を引き継ぐ() {
        let m = Main(); defer { m.clean() }
        UserDefaults.standard.set(["0.000000, 0.000000, 230.000000, 720.000000, NO, NO",
                                   "231.000000, 0.000000, 340.000000, 720.000000, NO, NO",
                                   "572.000000, 0.000000, 568.000000, 720.000000, NO, NO"],
                                  forKey: "NSSplitView Subview Frames MainSplit")
        let old = Main(keepsLayout: true); defer { old.clean() }
        old.window.layoutIfNeeded()
        #expect(abs(old.sideColumn - 230) < 1, "\(old.side)")
        #expect(abs(old.thickness(.left) - 340) < 1, "\(old.thickness(.left))")
    }

    @Test(arguments: [Position.top, .bottom])
    func 上下でも最小の高さがあり書き込み欄を開いてもレスが読める(position: ArrangedPosition) async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(20)
        // 左右の並びで低くした窓から切り替えても、足りる高さになる
        m.window.setContentSize(NSSize(width: 900, height: 300))
        m.window.layoutIfNeeded()
        try await m.place(position)
        #expect(m.window.contentView!.frame.height >= 493 && m.window.contentMinSize.height >= 493,
                "\(m.window.contentView!.frame) \(m.window.contentMinSize)")
        m.posts.openCompose()
        m.window.layoutIfNeeded()
        let threads = m.frame(m.controller.threadList)
        let readable = m.frame(m.posts.scroll as NSView).height - m.composer.view.frame.height - 12
        #expect(threads.height >= (position == .top ? 192 : 140) && m.frame(m.posts).height >= 300,
                "\(threads) \(m.frame(m.posts))")
        #expect(readable >= 80, "\(readable)")
        try await m.place(.left)
        #expect(m.window.contentMinSize.height == 0)
    }

    @Test func 削除の後は境目を書き戻さない() async throws {
        let m = Main(); defer { m.clean() }
        let defaults = UserDefaults(suiteName: m.suite)!
        m.window.layoutIfNeeded()
        Uninstaller.forgetLayout(of: [m.window])
        defaults.removePersistentDomain(forName: m.suite)
        m.content.splitView.setPosition(330, ofDividerAt: 0)
        m.window.layoutIfNeeded()
        #expect(defaults.object(forKey: "ThreadListWidth") == nil)
    }
}

private extension Main {
    func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: nil) }
}
