import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 分割位置とウインドウの位置は本体の UserDefaults に書かれるので、終わったら元へ戻す
@MainActor private final class Main {
    private static let keys = ["NSSplitView Subview Frames MainSplit", "NSWindow Frame Main"]
    private let saved = Main.keys.map { UserDefaults.standard.object(forKey: $0) }
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let transport = DatTransport()
    let preferences: Preferences
    let model: AppModel
    let controller: MainWindowController

    init() {
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                         now: { Date(timeIntervalSince1970: 1_800_000_000) })
        controller = MainWindowController(model: model, preferences: preferences, defaults: UserDefaults(suiteName: suite)!)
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
        #expect(menu.items.map { $0.submenu?.title } == ["いたまえ", "ファイル", "編集", "表示", "ウインドウ"])
        let view = try #require(menu.items[3].submenu?.items.first)
        #expect(view.title == "ツリーで表示" && view.keyEquivalent == "T" && view.keyEquivalentModifierMask == .command)
    }

    @Test func 自動更新と自動スクロールはボタンとメニューで切り替える() async throws {
        let m = Main(); defer { m.clean() }
        let refresh = try #require(try m.item("autoRefresh").view as? NSButton)
        let follow = try #require(try m.item("autoScroll").view as? NSButton)
        #expect(refresh.accessibilityLabel() == "自動更新" && follow.accessibilityLabel() == "自動スクロール")
        #expect(refresh.state == .off && follow.state == .off && follow.isEnabled)
        refresh.performClick(nil)
        follow.performClick(nil)
        #expect(m.preferences.autoRefresh && m.preferences.autoScroll)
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

        // ツリーでは新着が途中に入るので、自動スクロールは押せず理由を出す
        m.preferences.showsTree = true
        try await m.wait { !follow.isEnabled }
        #expect(follow.toolTip?.contains("ツリー") == true && follow.accessibilityHelp()?.contains("ツリー") == true)
        #expect(!m.controller.validateMenuItem(followEntry) && followEntry.toolTip?.contains("ツリー") == true)
        m.preferences.showsTree = false
        try await m.wait { follow.isEnabled }
        #expect(follow.state == .on)
    }
}
