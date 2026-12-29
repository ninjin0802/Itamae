import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private extension Side {
    var field: NSSearchField { sidebar.field }
    var titles: [String] { (0..<outline.numberOfRows).map(title) }

    func type(_ text: String) {
        field.stringValue = text
        field.sendAction(field.action, to: field.target)
    }

    /// 欄に入力中のキー操作。欄の編集用の文字欄に渡す
    func command(_ selector: Selector) throws {
        if field.currentEditor() == nil { window.makeFirstResponder(field) }
        try #require(field.currentEditor() as? NSTextView).doCommand(by: selector)
    }

    var fieldHasFocus: Bool { (window.firstResponder as? NSTextView)?.delegate === field }
}

private let unfiltered = ["お気に入り", "板を右クリックして\n追加できます", "保存済み", "読んだスレ", "板一覧", "c1", "c2"]

@MainActor struct BoardSearchTests {
    @Test(arguments: [
        ("news4vip", true), ("NEWS4", true), ("ｎｅｗｓ４ｖｉｐ", true), ("vip", true),
        ("にゅーす", true), ("ニュース", true), ("ﾆｭｰｽ", true), ("ｖｉｐ　ニュース", true), ("  ニュー   news ", true),
        ("ニュース 速報", false), ("news4vipp", false),
    ])
    func 名前か英字名に言葉をすべて含む板が一致する(text: String, matches: Bool) {
        let board = Board(name: "ニュー速VIP（にゅーす）", host: "h", directory: "news4vip")
        #expect(SidebarViewController.board(board, contains: SidebarViewController.words(text)) == matches)
    }

    @Test func 半角の濁点は全角と同じ() {
        let board = Board(name: "ゲーム速報", host: "h", directory: "game")
        #expect(SidebarViewController.board(board, contains: SidebarViewController.words("ｹﾞｰﾑ")))
    }

    @Test func 絞ると一致した分類を開きお気に入りも絞り読んだスレは出さない() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        s.model.toggleFavorite(Board(name: "board1", host: "egg.5ch.io", directory: "b1"))
        s.model.toggleFavorite(Board(name: "board4", host: "egg.5ch.io", directory: "b4"))
        try await s.wait { s.title(2) == "board4" }
        s.type("Ｂ１")
        #expect(s.titles == ["お気に入り", "board1", "板一覧", "c1", "board1", "c2", "board10", "board11"])
        // 分類名は探さない
        s.type("c1")
        #expect(s.titles == ["見つかりませんでした"])
        #expect(!s.sidebar.outlineView(s.outline, shouldSelectItem: s.outline.item(atRow: 0)!))
        try s.command(#selector(NSResponder.insertNewline(_:)))
        try s.command(#selector(NSResponder.moveDown(_:)))
        #expect(s.outline.selectedRow == -1 && s.model.selection == nil)
        #expect(await s.transport.requests.count == 1)
    }

    @Test func 打つと絞られる() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        s.window.makeFirstResponder(s.field)
        try #require(s.field.currentEditor() as? NSTextView)
            .insertText("board4", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await s.wait { s.titles == ["板一覧", "c2", "board4"] }
    }

    @Test func 消すと開閉とスクロール位置が戻り覚えた開閉は変わらない() async throws {
        let s = Side(height: 180); defer { s.clean() }
        try await s.start()
        s.outline.expandItem(s.outline.item(atRow: 5))
        s.outline.scrollRowToVisible(8)
        let y = s.clip.bounds.minY
        #expect(y > 0)
        for clear in [
            { s.type("") },
            { try s.command(#selector(NSResponder.cancelOperation(_:))) },
            { try #require((s.field.cell as? NSSearchFieldCell)?.cancelButtonCell).performClick(s.field) },
        ] as [() throws -> Void] {
            s.type("board")
            #expect(s.outline.numberOfRows == 15 && s.clip.bounds.minY == 0)
            // 絞っている間の開閉は覚えない
            s.outline.collapseItem(s.outline.item(atRow: 1))
            s.outline.expandItem(s.outline.item(atRow: 1))
            s.outline.collapseItem(s.outline.item(atRow: 1))
            #expect(s.expanded == ["category/c1"])
            try clear()
            #expect(s.field.stringValue.isEmpty && s.outline.numberOfRows == 10)
            #expect(s.clip.bounds.minY == y && s.expanded == ["category/c1"])
        }
    }

    @Test func 絞っている間に一覧やお気に入りが変わっても絞ったまま() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        s.type("board0")
        #expect(s.titles == ["板一覧", "c1", "board0"])
        // 右クリックでお気に入りに足せる
        let menu = NSMenu()
        s.sidebar.fill(menu, row: 2)
        let item = try #require(menu.items.first)
        #expect(item.title == "お気に入りに追加")
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        try await s.wait { s.titles == ["お気に入り", "board0", "板一覧", "c1", "board0"] }
        await s.transport.move(to: "new.5ch.io")
        await s.model.start()
        try await s.wait { s.model.favorites.first?.host == "new.5ch.io" }
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.titles == ["お気に入り", "board0", "板一覧", "c1", "board0"] && s.expanded.isEmpty)
        s.type("")
        #expect(s.titles == ["お気に入り", "board0", "保存済み", "読んだスレ", "板一覧", "c1", "c2"])
    }

    @Test func リターンで最初の一致を開き消しても選んだまま() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        // 何も打っていなければ開かない
        try s.command(#selector(NSResponder.insertNewline(_:)))
        #expect(s.model.selection == nil)
        s.outline.expandItem(s.outline.item(atRow: 6))
        s.type("board1")
        try s.command(#selector(NSResponder.insertNewline(_:)))
        try await s.wait { s.model.selection == .board(Board(name: "board1", host: "egg.5ch.io", directory: "b1")) }
        #expect(s.selectedTitle == "board1" && s.fieldHasFocus)
        s.type("board1 b10")
        #expect(s.outline.selectedRow == -1)
        s.type("board1")
        #expect(s.selectedTitle == "board1")
        s.outline.expandItem(s.outline.item(atRow: 1))
        s.type("board4")
        try s.command(#selector(NSResponder.insertNewline(_:)))
        try await s.wait { s.model.selection == .board(Board(name: "board4", host: "egg.5ch.io", directory: "b4")) }
        s.type("")
        #expect(s.selectedTitle == "board4")
    }

    @Test func 下矢印で一覧の最初の一致へ移る() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        s.type("board4")
        try s.command(#selector(NSResponder.moveDown(_:)))
        #expect(s.window.firstResponder === s.outline && s.selectedTitle == "board4")
    }

    @Test func 変換中のキーは奪わない() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        s.type("board4")
        s.window.makeFirstResponder(s.field)
        let editor = try #require(s.field.currentEditor() as? NSTextView)
        editor.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0),
                             replacementRange: NSRange(location: NSNotFound, length: 0))
        for selector in [#selector(NSResponder.insertNewline(_:)), #selector(NSResponder.moveDown(_:)),
                         #selector(NSResponder.cancelOperation(_:))] {
            #expect(!s.sidebar.control(s.field, textView: editor, doCommandBy: selector))
        }
        #expect(s.fieldHasFocus && s.model.selection == nil && s.outline.selectedRow == -1)
    }
}

extension ToolbarTests {
    @Test func 板の検索はメニューで欄へ移りシートの間は押せない() throws {
        let m = Main(); defer { m.clean() }
        let item = try #require(NSApp.mainMenu?.item(withTitle: "編集")?.submenu?.item(withTitle: "板を検索"))
        #expect(item.keyEquivalent == "b" && item.keyEquivalentModifierMask == [.command, .option])
        #expect(m.controller.validateMenuItem(item))
        NSApp.sendAction(try #require(item.action), to: m.controller, from: item)
        let field = m.controller.sidebar.field
        #expect((m.controller.window?.firstResponder as? NSTextView)?.delegate === field)
    }

    @Test func 開いた直後の入力先は板の検索欄にしない() throws {
        let m = Main(); defer { m.clean() }
        let window = try #require(m.controller.window)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        #expect((window.firstResponder as? NSTextView)?.delegate !== m.controller.sidebar.field)
    }

    // 画像は xcresult の添付から取り出す。欄が信号ボタンとツールバーに重ならず、一番狭い幅でも切れないことも見る
    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua], [CGFloat(190), 170])
    func 板の検索の画像(appearance: NSAppearance.Name, width: CGFloat) async throws {
        let m = Main(); defer { m.clean() }
        let window = try #require(m.controller.window)
        window.appearance = NSAppearance(named: appearance)
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        let split = try #require(window.contentViewController as? NSSplitViewController)
        split.splitView.setPosition(width, ofDividerAt: 0)
        // DatTransport は Shift_JIS で返すので、JSON の中の日本語は \u で書く
        await m.transport.set("https://menu.5ch.io/bbsmenu.json", #"""
        {"menu_list":[{"category_name":"\u30cb\u30e5\u30fc\u30b9","category_content":[
        {"board_name":"\u30cb\u30e5\u30fc\u30b9\u901f\u5831+","url":"https://egg.5ch.io/newsplus/"},
        {"board_name":"\u30cb\u30e5\u30fc\u901fVIP","url":"https://egg.5ch.io/news4vip/"}]},
        {"category_name":"\u8da3\u5473","category_content":[{"board_name":"\u6599\u7406","url":"https://egg.5ch.io/cook/"}]}]}
        """#)
        await m.model.start()
        let sidebar = m.controller.sidebar
        try await m.wait { sidebar.outline.numberOfRows == 7 }
        func shoot(_ name: String) throws {
            window.layoutIfNeeded()
            let field = sidebar.field.convert(sidebar.field.bounds, to: nil)
            let side = sidebar.view.convert(sidebar.view.bounds, to: nil)
            #expect(field.maxY <= window.contentLayoutRect.maxY && field.minX >= side.minX && field.maxX <= side.maxX,
                    "\(field) \(side) \(window.contentLayoutRect)")
            let view = try #require(window.contentView?.superview)
            let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            Attachment.record(try #require(bitmap.representation(using: .png, properties: [:])),
                              named: "search-\(appearance == .aqua ? "light" : "dark")-\(Int(width))-\(name).png")
        }
        try shoot("before")
        sidebar.field.stringValue = "にゅー"
        sidebar.field.sendAction(sidebar.field.action, to: sidebar.field.target)
        try shoot("after")
    }
}
