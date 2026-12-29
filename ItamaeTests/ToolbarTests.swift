import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 分割位置とウインドウの位置は本体の UserDefaults に書かれるので、終わったら元へ戻す
@MainActor final class Main {
    private static let keys = ["NSSplitView Subview Frames MainSplit", "NSWindow Frame Main"]
    private let saved = Main.keys.map { UserDefaults.standard.object(forKey: $0) }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let transport = DatTransport()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let preferences: Preferences
    private(set) var model: AppModel!
    let controller: MainWindowController

    init(oldAutoScroll: Bool = false, keepsLayout: Bool = false) {
        // 利用者が板一覧を隠して使っていても、テストは初期の形から始める（値は saved に控えてあり clean で戻る）
        if !keepsLayout { for key in Main.keys { UserDefaults.standard.removeObject(forKey: key) } }
        if oldAutoScroll { UserDefaults(suiteName: suite)!.set(true, forKey: "autoScroll") }
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        weak var this: Main?
        model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                         now: { this?.now ?? Date() })
        controller = MainWindowController(model: model, preferences: preferences, defaults: UserDefaults(suiteName: suite)!,
                                          searchTransport: transport)
        this = self
        controller.posts.reducesMotion = { true }
    }

    var posts: PostsViewController { controller.posts }
    var y: CGFloat { posts.scroll.contentView.bounds.minY }
    var bottom: CGFloat { posts.text.frame.height - posts.scroll.contentView.bounds.height }

    func scroll(to y: CGFloat) {
        posts.scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        posts.scroll.reflectScrolledClipView(posts.scroll.contentView)
    }

    func open(_ count: Int) async throws {
        await transport.set(datURL(viewA), dat(count))
        await model.open(viewA, host: host)
        try await wait { posts.ranges.count == count }
    }

    func arrive(_ count: Int) async throws {
        await transport.set(datURL(viewA), dat(count))
        now += 11
        await model.refresh()
        try await wait { posts.ranges.count == count }
    }

    var string: String { posts.text.string }
    var order: [Int] { posts.order }

    /// 本文の順（ツリーでは番号順にならない）
    var isNumberOrder: Bool {
        posts.ranges.sorted { $0.key < $1.key }.map(\.value.location) == posts.ranges.values.map(\.location).sorted()
    }

    func item(_ identifier: String) throws -> NSToolbarItem {
        try #require(controller.window?.toolbar?.items.first { $0.itemIdentifier.rawValue == identifier })
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    func clean() {
        controller.window?.contentViewController = nil
        model.flush()
        for (key, value) in zip(Self.keys, saved) { UserDefaults.standard.set(value, forKey: key) }
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor @Suite(.serialized) struct ToolbarTests {
    @Test func 出していないウインドウは既読を数えない側になる() {
        let main = Main(); defer { main.clean() }
        #expect(!main.posts.isWindowVisible())
    }

    @Test func 書き込みボタンは開閉を切り替えスレがなければ押せない() async throws {
        let m = Main(); defer { m.clean() }
        let item = try m.item("compose")
        #expect(item.label == "書き込む" && item.toolTip?.contains("⌘N") == true && item.image != nil)
        #expect(!m.controller.validateToolbarItem(item))
        await m.transport.set(datURL(viewA), dat(2))
        await m.model.open(viewA, host: host)
        #expect(m.controller.validateToolbarItem(item))
        let action = try #require(item.action)
        NSApp.sendAction(action, to: item.target, from: item)
        #expect(m.controller.posts.isComposeOpen)
        NSApp.sendAction(action, to: item.target, from: item)
        #expect(!m.controller.posts.isComposeOpen)
    }

    @Test func スレを立てるは板を選んでいるときだけ押せてシートを1つ開く() async throws {
        let m = Main(); defer { m.clean() }
        var presented: [NewThreadSheet] = []
        m.controller.presentSheet = { _, sheet in presented.append(sheet) }
        let item = try m.item("newThread")
        let entry = try #require(NSApp.mainMenu?.item(withTitle: "ファイル")?.submenu?.item(withTitle: "新しいスレを立てる…"))
        #expect(item.label == "スレを立てる" && item.image != nil)
        #expect(entry.keyEquivalent == "N" && entry.keyEquivalentModifierMask == .command)
        #expect(!m.controller.validateToolbarItem(item) && !m.controller.validateMenuItem(entry))
        await m.model.select(.board(Board(name: "板", host: host, directory: "soft")))
        #expect(m.controller.validateToolbarItem(item) && m.controller.validateMenuItem(entry))
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        m.controller.openNewThread(nil)
        #expect(presented.count == 1 && presented[0].board.directory == "soft")
        presented[0].cancelOperation(nil)
        #expect(m.controller.newThread == nil)
    }

    @Test func 並びの向きはメニューで選べ選択と前後のスレを保ってすぐ並び直す() async throws {
        let m = Main(); defer { m.clean() }
        let menu = try #require((try m.item("sort") as? NSMenuToolbarItem)?.menu)
        func checked() -> [String] { menu.update(); return menu.items.filter { $0.state == .on }.map(\.title) }
        func choose(_ title: String) throws {
            menu.update()
            let entry = try #require(menu.item(withTitle: title))
            NSApp.sendAction(try #require(entry.action), to: entry.target, from: entry)
        }
        #expect(checked() == ["勢い順", "降順（多い順）"])
        #expect(menu.items.map(\.isSeparatorItem) == [false, false, false, true, false, false])

        m.controller.threadList.loadViewIfNeeded()
        let list = m.controller.threadList
        let board = Board(name: "板", host: host, directory: "soft")
        let a = ThreadID(board: "soft", key: "1700000001")!, b = ThreadID(board: "soft", key: "1700000002")!
        await m.transport.set("https://\(host)/soft/subject.txt",
                              "\(a.key).dat<>apple (1)\n\(b.key).dat<>banana (5)\n")
        await m.transport.set("https://\(host)/soft/dat/\(a.key).dat", dat(1))
        await m.transport.set("https://\(host)/soft/dat/\(b.key).dat", dat(5))
        await m.model.select(.board(board))
        try choose("レス数順")
        await m.model.open(a, host: board.host)
        await m.model.open(b, host: board.host)
        try await m.wait { list.rows.map(\.id) == [b, a] && list.table.selectedRow == 0 }

        try choose("昇順（少ない順）")
        #expect(m.preferences.threadAscending && checked() == ["レス数順", "昇順（少ない順）"])
        try await m.wait { list.rows.map(\.id) == [a, b] && list.table.selectedRow == 1 }
        #expect(m.model.canGo(-1) && !m.model.canGo(1))

        try choose("板の順")
        #expect(checked() == ["板の順", "昇順（板の下から）"])
        try choose("降順（板の上から）")
        #expect(!m.preferences.threadAscending && checked() == ["板の順", "降順（板の上から）"])
    }

    @Test func 番号順とツリーはツールバーとメニューで切り替える() throws {
        let m = Main(); defer { m.clean() }
        let group = try #require(try m.item("mode") as? NSToolbarItemGroup)
        #expect(group.subitems.map(\.label) == ["番号順", "ツリー"] && group.selectedIndex == 0)
        group.selectedIndex = 1
        NSApp.sendAction(try #require(group.action), to: group.target, from: group)
        #expect(m.preferences.showsTree)

        let entry = NSMenuItem(title: "", action: #selector(MainWindowController.toggleTree(_:)), keyEquivalent: "")
        #expect(m.controller.validateMenuItem(entry) && entry.state == .on)
        m.controller.toggleTree(nil)
        #expect(!m.preferences.showsTree)
        #expect(m.controller.validateMenuItem(entry) && entry.state == .off)

        let menu = try #require(NSApp.mainMenu)
        #expect(menu.items.map { $0.submenu?.title } == ["いたまえ", "ファイル", "編集", "表示", "移動", "ウインドウ"])
        let view = try #require(menu.items[3].submenu?.item(withTitle: "ツリーで表示"))
        #expect(view.keyEquivalent == "T" && view.keyEquivalentModifierMask == .command)
    }

    @Test func 自動更新と自動スクロールはボタンとメニューで切り替える() async throws {
        let m = Main(); defer { m.clean() }
        let refresh = try #require(try m.item("autoRefresh").view as? NSButton)
        #expect(refresh.state == .on)
        m.controller.toggleAutoRefresh(nil)
        let follow = try #require(try m.item("autoScroll").view as? NSButton)
        #expect(refresh.accessibilityLabel() == "自動更新" && follow.accessibilityLabel() == "自動スクロール")
        #expect(refresh.state == .off && follow.state == .off && !follow.isEnabled)
        await m.transport.set(datURL(viewA), dat(2))
        await m.model.open(viewA, host: host)
        try await m.wait { follow.isEnabled }
        refresh.performClick(nil)
        follow.performClick(nil)
        #expect(m.preferences.autoRefresh && m.posts.isFollowing)
        #expect(refresh.state == .on && follow.state == .on)

        let items = try #require(NSApp.mainMenu?.item(withTitle: "表示")?.submenu)
        for (title, key) in [("自動更新", "R"), ("自動スクロール", "L")] {
            let entry = try #require(items.item(withTitle: title))
            #expect(entry.keyEquivalent == key && entry.keyEquivalentModifierMask == .command)
        }
        let refreshEntry = NSMenuItem(title: "", action: #selector(MainWindowController.toggleAutoRefresh(_:)), keyEquivalent: "")
        let followEntry = NSMenuItem(title: "", action: #selector(MainWindowController.toggleAutoScroll(_:)), keyEquivalent: "")
        #expect(m.controller.validateMenuItem(refreshEntry) && refreshEntry.state == .on)
        #expect(m.controller.validateMenuItem(followEntry) && followEntry.state == .on)
        m.controller.toggleAutoRefresh(nil)
        try await m.wait { refresh.state == .off }
        // 利用者の操作でオフになったら、ボタンも戻る
        m.posts.stopFollowing()
        #expect(follow.state == .off && follow.contentTintColor == nil)
    }

    @Test func 自動スクロールは保存せず古い設定も読まない() async throws {
        let m = Main(oldAutoScroll: true); defer { m.clean() }
        let defaults = UserDefaults(suiteName: m.suite)!
        try await m.open(60)
        #expect(!m.posts.isFollowing && m.y == 0)
        defaults.removeObject(forKey: "autoScroll")
        m.controller.toggleAutoScroll(nil)
        #expect(m.posts.isFollowing && defaults.object(forKey: "autoScroll") == nil)
    }

    @Test func 自動スクロールをオンにすると途中からでも末尾へ移り新着に付いていきオフでは動かない() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(60)
        m.scroll(to: 0)
        m.controller.toggleAutoScroll(nil)
        #expect(m.posts.isFollowing && m.bottom > 100 && abs(m.y - m.bottom) < 1, "\(m.y) \(m.bottom)")
        try await m.arrive(70)
        #expect(abs(m.y - m.bottom) < 1, "\(m.y) \(m.bottom)")
        m.scroll(to: 40)
        m.controller.toggleAutoScroll(nil)
        #expect(!m.posts.isFollowing && m.y == 40)
    }

    /// ツリーで追いかけていて、61 と 62（61 は 2 への返信）が下に届いた状態
    private func followingTree(_ m: Main) async throws -> NSButton {
        m.preferences.showsTree = true
        await m.transport.set(datURL(viewA), dat(60, Self.replies))
        await m.model.open(viewA, host: host)
        try await m.wait { m.posts.ranges.count == 60 }
        let follow = try #require(try m.item("autoScroll").view as? NSButton)
        #expect(follow.state == .off)
        m.scroll(to: 0)
        follow.performClick(nil)
        #expect(m.preferences.showsTree && m.posts.isFollowing && follow.state == .on)
        #expect(m.bottom > 100 && abs(m.y - m.bottom) < 1, "\(m.y) \(m.bottom)")
        await m.transport.set(datURL(viewA), dat(62, Self.replies))
        m.now += 11
        await m.model.refresh()
        try await m.wait { m.posts.ranges.count == 62 }
        #expect(Array(m.order.suffix(2)) == [61, 62])
        return follow
    }

    private static func replies(_ number: Int) -> String {
        number == 30 || number == 61 ? "&gt;&gt;2" : "本文\(number) <br> 2行目"
    }

    @Test func ツリーで切ると下に並べた分を中へ入れ先頭のレスを動かさない() async throws {
        let m = Main(); defer { m.clean() }
        let follow = try await followingTree(m)
        #expect(m.string.contains("ここから新着順"))
        m.scroll(to: m.posts.top(of: 20)! - 5)
        follow.performClick(nil)
        #expect(!m.posts.isFollowing && m.preferences.showsTree && !m.string.contains("新着順"))
        #expect(Array(m.order.prefix(4)) == [1, 2, 30, 61])
        #expect(abs(m.posts.top(of: 20)! - m.y - 5) < 1, "\(m.posts.top(of: 20)! - m.y)")
    }

    @Test func 外れた後の更新は追いかけていなければ中へ入れる() async throws {
        let m = Main(); defer { m.clean() }
        _ = try await followingTree(m)
        // 追いかけている間の更新は、並びを変えない
        m.controller.refresh(nil)
        #expect(Array(m.order.suffix(2)) == [61, 62])
        m.posts.stopFollowing()
        #expect(Array(m.order.suffix(2)) == [61, 62])
        m.scroll(to: m.posts.top(of: 20)! - 5)
        // 新着がなくても入れ直す
        m.now += 11
        m.controller.refresh(nil)
        #expect(Array(m.order.prefix(4)) == [1, 2, 30, 61] && !m.string.contains("新着順"))
        #expect(abs(m.posts.top(of: 20)! - m.y - 5) < 1)
    }

    @Test(arguments: [false, true]) func 番号順との切り替えとタブの往復でも中へ入れる(byTab: Bool) async throws {
        let m = Main(); defer { m.clean() }
        let follow = try await followingTree(m)
        if byTab {
            await m.transport.set(datURL(viewB), dat(2))
            await m.model.open(viewB, host: host, newTab: true)
            try await m.wait { m.posts.ranges.count == 2 }
            await m.model.open(viewA, host: host)
            try await m.wait { m.posts.ranges.count == 62 }
        } else {
            m.preferences.showsTree = false
            try await m.wait { m.isNumberOrder }
            #expect(!m.posts.isFollowing && !m.string.contains("新着順"))
            m.preferences.showsTree = true
            try await m.wait { !m.isNumberOrder }
        }
        #expect(!m.posts.isFollowing && follow.state == .off && !m.string.contains("新着順"))
        #expect(Array(m.order.prefix(4)) == [1, 2, 30, 61])
    }

    @Test(arguments: [false, true]) func スレを開いていないときは押してもオンにならない(tree: Bool) async throws {
        let m = Main(); defer { m.clean() }
        m.preferences.showsTree = tree
        let follow = try #require(try m.item("autoScroll").view as? NSButton)
        let entry = NSMenuItem(title: "", action: #selector(MainWindowController.toggleAutoScroll(_:)), keyEquivalent: "")
        m.controller.toggleAutoScroll(nil)
        #expect(!m.posts.isFollowing && m.preferences.showsTree == tree)
        #expect(!follow.isEnabled && follow.state == .off && !m.controller.validateMenuItem(entry))
        m.preferences.showsTree = false
        try await m.open(60)
        #expect(!m.posts.isFollowing && m.y == 0 && m.bottom > 100, "\(m.y) \(m.bottom)")
    }
}
