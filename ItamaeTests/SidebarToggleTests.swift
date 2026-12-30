import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private extension Main {
    var window: NSWindow { controller.window! }
    var split: NSSplitViewController { window.contentViewController as! NSSplitViewController }
    var isHidden: Bool { split.splitViewItems[0].isCollapsed }

    func toggleEntry() throws -> NSMenuItem {
        try #require(NSApp.mainMenu?.item(withTitle: "表示")?.submenu?.items.first)
    }

    func title() throws -> String {
        let entry = try toggleEntry()
        #expect(controller.validateMenuItem(entry))
        return entry.title
    }

    func show() {
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        settle()
    }

    func settle() {
        window.layoutIfNeeded()
        RunLoop.main.run(until: Date() + 0.1)
    }

    func toggle() throws {
        NSApp.sendAction(try #require(try toggleEntry().action), to: controller, from: nil)
    }
}

extension ToolbarTests {
    @Test func 表示メニューの一番上で板一覧を隠して出せる() throws {
        let m = Main(); defer { m.clean() }
        let entry = try m.toggleEntry()
        #expect(entry.keyEquivalent == "s" && entry.keyEquivalentModifierMask == [.command, .control])
        #expect(try !m.isHidden && m.title() == "板一覧を隠す")
        try m.toggle()
        #expect(try m.isHidden && m.title() == "板一覧を表示")
        try m.toggle()
        #expect(try !m.isHidden && m.title() == "板一覧を隠す")
    }

    @Test func ツールバーの標準のボタンは隠している間も押せる() throws {
        let m = Main(); defer { m.clean() }
        let identifiers = try #require(m.window.toolbar).items.map(\.itemIdentifier)
        #expect(identifiers.prefix(2) == [.toggleSidebar, .sidebarTrackingSeparator])
        let item = try m.item(NSToolbarItem.Identifier.toggleSidebar.rawValue)
        // 入力先がウインドウそのものでも届くこと
        for responder in [m.controller.threadList.table as NSResponder, m.window] {
            #expect(m.window.makeFirstResponder(responder))
            let before = m.isHidden
            #expect(m.window.firstResponder!.tryToPerform(try #require(item.action), with: item) || item.target != nil)
            if let target = item.target { NSApp.sendAction(item.action!, to: target, from: item) }
            #expect(m.isHidden != before)
        }
    }

    @Test(arguments: ["メニュー", "ドラッグ"]) func 板一覧に入力先があるまま隠すとスレ一覧へ移る(way: String) throws {
        let m = Main(); defer { m.clean() }
        let sidebar = m.controller.sidebar
        for responder in [sidebar.outline as NSView, sidebar.field] {
            m.split.splitViewItems[0].isCollapsed = false
            #expect(m.window.makeFirstResponder(responder))
            // 仕切りをドラッグして閉じたときはメニューを通らない
            if way == "メニュー" { try m.toggle() } else { m.split.splitViewItems[0].isCollapsed = true }
            #expect(m.isHidden && m.window.firstResponder === m.controller.threadList.table)
        }
    }

    @Test func ほかの列の入力先は隠しても変えない() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(3)
        #expect(m.window.makeFirstResponder(m.posts.text))
        try m.toggle()
        #expect(m.isHidden && m.window.firstResponder === m.posts.text)
    }

    @Test func 隠していても板一覧へ移ると出る() throws {
        let m = Main(); defer { m.clean() }
        try m.toggle()
        m.controller.focusBoards(nil)
        #expect(try !m.isHidden && m.window.firstResponder === m.controller.sidebar.outline && m.title() == "板一覧を隠す")
        try m.toggle()
        m.controller.searchBoards(nil)
        #expect(!m.isHidden && (m.window.firstResponder as? NSText)?.delegate === m.controller.sidebar.field)
    }

    // 分割の位置は、出ているウインドウでだけ書かれる。動きの付く開閉は画面外では終わらないので、直接切り替える。
    @Test func 板一覧を隠している間は案内文に出し方を書く() async throws {
        let m = Main(); defer { m.clean() }
        m.controller.threadList.loadViewIfNeeded()
        let placeholder = m.controller.threadList.placeholder
        try await m.wait { placeholder.stringValue == "左の一覧から板を選んでください" }
        for (hidden, text) in [(true, "板一覧を表示して（⌃⌘S）、板を選んでください"), (false, "左の一覧から板を選んでください")] {
            m.split.splitViewItems[0].isCollapsed = hidden
            try await m.wait { placeholder.stringValue == text }
        }
    }

    // 間に await がないので、ほかのテストの窓が同じ名前で保存することはない
    @Test func 隠したことと列の幅は作り直した窓でも保つ() {
        let first = Main(); defer { first.clean() }
        first.show()
        first.split.splitView.setPosition(230, ofDividerAt: 0)
        first.settle()
        let width = first.sideColumn
        first.split.splitViewItems[0].isCollapsed = true
        first.settle()
        first.window.orderOut(nil)

        let second = Main(keepsLayout: true); defer { second.clean() }
        second.show()
        defer { second.window.orderOut(nil) }
        #expect(second.isHidden)
        second.split.splitViewItems[0].isCollapsed = false
        second.settle()
        #expect(abs(second.sideColumn - width) < 1, "\(second.side) \(width)")
    }
}
