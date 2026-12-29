import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor struct ReplyTests {
    private func shown(_ count: Int = 3, _ body: (Int) -> String = { "本文\($0)" }) async throws -> Screen {
        let s = Screen()
        await s.transport.set(datURL(viewA), dat(count, body))
        try await s.open(viewA, count: count)
        return s
    }

    private func message(_ s: Screen) -> String { s.controller.composer.body.string }

    /// 利用者の操作は1回ずつなので、取り消しのまとまりを分ける
    private func turn() async throws { try await Task.sleep(for: .milliseconds(20)) }

    private func type(_ s: Screen, _ string: String, cursor: Int? = nil, length: Int = 0) async throws {
        s.controller.openCompose()
        let body = s.controller.composer.body
        body.insertText(string, replacementRange: NSRange(location: 0, length: (body.string as NSString).length))
        if let cursor { body.setSelectedRange(NSRange(location: cursor, length: length)) }
        try await turn()
    }

    private func rightClick(_ s: Screen, _ point: NSPoint) throws -> NSMenu {
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: s.controller.text.convert(point, to: nil), modifierFlags: [], timestamp: 0,
            windowNumber: s.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        return try #require(s.controller.text.menu(for: event))
    }

    private func center(_ s: Screen, _ number: Int) throws -> NSPoint {
        let card = try #require(s.controller.cardRect(number))
        return NSPoint(x: card.maxX - 20, y: card.midY)
    }

    @Test func 空の本文には番号と改行が入り欄が開いて下書きに残る() async throws {
        let s = try await shown(); defer { s.clean() }
        #expect(!s.controller.isComposeOpen)
        s.controller.reply(to: 2)
        #expect(s.controller.isComposeOpen && s.window.firstResponder === s.controller.composer.body)
        #expect(message(s) == ">>2\n")
        #expect(s.controller.composer.body.selectedRange() == NSRange(location: 4, length: 0))
        #expect(s.model.draft(for: viewA).message == ">>2\n")
    }

    @Test(arguments: [("abc", 3, 0, "abc\n>>2\n"), ("abc\n", 4, 0, "abc\n>>2\n"), ("abcdef", 3, 0, "abc\n>>2\ndef"),
                      ("abc\ndef", 4, 0, "abc\n>>2\ndef"), ("abcdef", 1, 2, "abc\n>>2\ndef")])
    func 書きかけは消さずに入れる(draft: String, cursor: Int, length: Int, expected: String) async throws {
        let s = try await shown(); defer { s.clean() }
        try await type(s, draft, cursor: cursor, length: length)
        s.controller.reply(to: 2)
        #expect(message(s) == expected)
        #expect(s.model.draft(for: viewA).message == expected)
    }

    @Test func 続けて返信でき取り消しは1回ずつ戻る() async throws {
        let s = try await shown(); defer { s.clean() }
        s.controller.openCompose()
        let body = s.controller.composer.body
        let undo = try #require(body.undoManager)
        // テストには利用者の操作の区切りがないので、手で区切る
        undo.groupsByEvent = false
        func once(_ action: () -> Void) {
            undo.beginUndoGrouping()
            action()
            undo.endUndoGrouping()
        }
        once { body.insertText("abc", replacementRange: NSRange(location: 0, length: 0)) }
        once { s.controller.reply(to: 1) }
        once { s.controller.reply(to: 3) }
        #expect(message(s) == "abc\n>>1\n>>3\n")
        undo.undo()
        try await turn()
        #expect(message(s) == "abc\n>>1\n" && s.model.draft(for: viewA).message == "abc\n>>1\n")
        undo.undo()
        try await turn()
        #expect(message(s) == "abc" && s.model.draft(for: viewA).message == "abc")
    }

    @Test func 保存してあった下書きの後ろに入る() async throws {
        let s = try await shown(); defer { s.clean() }
        s.model.setDraft(Draft(name: "", mail: "", message: "前の文"), for: viewA)
        s.controller.reply(to: 2)
        #expect(message(s) == "前の文\n>>2\n")
    }

    @Test func 変換中と過去ログでは入らずボタンもメニューも使えない() async throws {
        let s = try await shown(); defer { s.clean() }
        s.controller.select(post: 2)
        #expect(!s.controller.replyButton.isHidden)
        s.controller.openCompose()
        let body = s.controller.composer.body
        body.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        try await s.wait { s.controller.replyButton.isHidden }
        s.controller.reply(to: 2)
        #expect(message(s) == "に")
        body.insertText("", replacementRange: body.markedRange())
        try await s.wait { !s.controller.replyButton.isHidden }

        await s.transport.setStatus(datURL(viewA), 404)
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.replyButton.isHidden }
        #expect(!s.controller.canReply)
        s.controller.reply(to: 2)
        #expect(message(s) == "")
        let menu = try rightClick(s, center(s, 2))
        menu.update()
        #expect(menu.items.prefix(2).map(\.title) == ["このレスに返信", "引用して返信"])
        #expect(menu.items.prefix(2).allSatisfy { !$0.isEnabled })
    }

    @Test func 返信しても読んでいる位置は動かない() async throws {
        let s = try await shown(60); defer { s.clean() }
        s.scroll(to: try #require(s.controller.top(of: 20)) - 5)
        let gap = s.gap(20)
        s.controller.reply(to: 21)
        try await turn()
        s.controller.view.layoutSubtreeIfNeeded()
        #expect(abs(s.gap(20) - gap) < 1)
    }

    @Test func 送信中は返信できない() async throws {
        let s = try await shown(); defer { s.clean() }
        var during: (Bool, Bool)?
        var items: [Bool] = []
        s.controller.select(post: 2)
        await s.transport.answerPost(resnum: 4) {
            try? await s.wait { s.controller.replyButton.isHidden }
            during = (s.controller.canReply, s.controller.replyButton.isHidden)
            if let menu = try? self.rightClick(s, self.center(s, 2)) {
                menu.update()
                items = menu.items.prefix(2).map(\.isEnabled)
            }
        }
        s.model.sleep = { _ in }
        s.model.setDraft(Draft(name: "", mail: "", message: "書き込み"), for: viewA)
        await s.model.submitDraft()
        #expect(during?.0 == false && during?.1 == true && items == [false, false])
        try await s.wait { !s.controller.replyButton.isHidden }
    }

    @Test func ボタンは重ねたカードか選んだレスの見出しの右端に出て残らない() async throws {
        let s = try await shown(60); defer { s.clean() }
        let button = s.controller.replyButton
        #expect(button.isHidden)
        func check(_ number: Int) throws {
            let card = try #require(s.controller.cardRect(number))
            #expect(!button.isHidden && button.tag == number && button.superview === s.controller.text)
            #expect(abs(button.frame.maxX - (card.maxX - 8)) < 1, "\(button.frame) \(card)")
            #expect(button.frame.minY >= card.minY && button.frame.maxY < card.minY + 40, "\(button.frame) \(card)")
            #expect(button.accessibilityLabel() == ">>\(number) に返信" && button.title == "返信")
        }
        s.controller.hover(at: try center(s, 2))
        try check(2)
        s.controller.select(post: 1)
        try check(2)
        s.scroll(to: 1)
        try check(1)

        // 幅を変えても、ツリーに切り替えてもカードに付いていく
        s.window.setContentSize(NSSize(width: 450, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        try await turn()
        try check(1)
        s.preferences.showsTree = true
        try await turn()
        try check(1)

        // 選んだレスが画面の外へ出たら消え、押されたボタンは番号の返信になる
        s.scroll(to: s.controller.top(of: 40)!)
        s.controller.text.textLayoutManager!.textViewportLayoutController.layoutViewport()
        #expect(button.isHidden)
        s.controller.hover(at: try center(s, 40))
        try check(40)
        button.performClick(nil)
        #expect(message(s) == ">>40\n")

        await s.transport.set(datURL(viewB), dat(3))
        try await s.open(viewB, count: 3)
        try await turn()
        #expect(button.isHidden)
    }

    @Test func 欄に隠れたカードではボタンを出さない() async throws {
        let s = try await shown(60); defer { s.clean() }
        s.controller.openCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        let text = s.controller.text
        let top = text.convert(s.controller.composer.view.bounds, from: s.controller.composer.view).minY
        s.controller.hover(at: NSPoint(x: 100, y: top + 5))
        #expect(s.controller.replyButton.isHidden)
    }

    /// `from`（`to` があればそこまで）を選んでから、`number` のカードで右クリックして引用する
    private func quote(_ s: Screen, _ number: Int, from: String? = nil, to: String? = nil) throws {
        let string = s.string as NSString
        var selection = NSRange(location: 0, length: 0)
        if let from {
            let start = string.range(of: from)
            selection = NSUnionRange(start, to.map { string.range(of: $0) } ?? start)
        }
        s.controller.text.setSelectedRange(selection)
        let item = try rightClick(s, center(s, number)).items[1]
        #expect(item.title == "引用して返信")
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
    }

    private let lined: (Int) -> String = { " <br> \($0)の一行目 <br>  <br> \($0)の二行目 &gt;&gt;1 <br> " }

    @Test func 全文を引用し前後の空行は除いて途中の空行は記号だけにする() async throws {
        let s = try await shown(3, lined); defer { s.clean() }
        try quote(s, 2)
        #expect(message(s) == ">>2\n> 2の一行目\n>\n> 2の二行目 >>1\n", "\(message(s).debugDescription)")
        #expect(s.model.draft(for: viewA).message == message(s))
    }

    // 右クリックは選択の外を押すと、押した所の単語を選び直す
    @Test(arguments: [
        ("2の一行目", nil, "> 2の一行目\n"), ("2の一", nil, "> 2の一\n"),
        ("2の一行目", "2の二", "> 2の一行目\n>\n> 2の二\n"),
        // 別のレスだけなら全文、またぐ選択は押したレスの本文の分だけ
        ("3の一行目", nil, "> 2の一行目\n>\n> 2の二行目 >>1\n"),
        ("1の二行目", "2の一行目", "> 2の一行目\n"),
        ("2の二行目", "3の一", "> 2の二行目 >>1\n"),
    ] as [(String, String?, String)])
    func 選んだ部分を引用する(from: String, to: String?, expected: String) async throws {
        let s = try await shown(3, lined); defer { s.clean() }
        try quote(s, 2, from: from, to: to)
        #expect(message(s) == ">>2\n" + expected, "\(message(s).debugDescription)")
    }

    /// `number` の本文の `found` の上で右クリックする
    private func rightClick(_ s: Screen, on found: String) throws -> NSMenu {
        let rect = try #require(s.controller.rects((s.string as NSString).range(of: found)).first)
        return try rightClick(s, NSPoint(x: rect.minX + 3, y: rect.midY))
    }

    private func selected(_ s: Screen) -> String {
        (s.string as NSString).substring(with: s.controller.text.selectedRange())
    }

    private let worded: (Int) -> String = { "alpha beta \($0)" }

    // 閉じた通知は項目の動作より先に届くので、通知の直後はまだ単語を選んでいる
    @Test(arguments: ["", "beta 2"])
    func 右クリックで選ばれた単語は閉じた後に元へ戻りコピーには使える(before: String) async throws {
        let s = try await shown(3, worded); defer { s.clean() }
        let text = s.controller.text
        text.setSelectedRange((s.string as NSString).range(of: before))
        if before.isEmpty { text.setSelectedRange(NSRange(location: 0, length: 0)) }
        let menu = try rightClick(s, on: "alpha beta 1")
        text.didCloseMenu(menu, with: nil)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        #expect(text.writeSelection(to: board, type: .string))
        #expect(board.string(forType: .string) == "alpha")
        try await turn()
        #expect(selected(s) == before)

        let again = try rightClick(s, center(s, 2))
        let item = again.items[1]
        text.didCloseMenu(again, with: nil)
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        #expect(message(s) == ">>2\n> \(before.isEmpty ? "alpha beta 2" : before)\n", "\(message(s).debugDescription)")
    }

    @Test func 項目が選択を変えたときと本文が作り直されたときは戻さない() async throws {
        let s = try await shown(3, worded); defer { s.clean() }
        let text = s.controller.text
        func open() throws -> NSMenu {
            text.setSelectedRange((s.string as NSString).range(of: "beta 2"))
            return try rightClick(s, on: "alpha beta 1")
        }
        var menu = try open()
        text.didCloseMenu(menu, with: nil)
        text.setSelectedRange((s.string as NSString).range(of: "beta 3"))
        try await turn()
        #expect(selected(s) == "beta 3")

        menu = try open()
        text.didCloseMenu(menu, with: nil)
        s.preferences.showsTree = true
        s.preferences.fontSize += 4
        try await turn()
        let rebuilt = text.selectedRange()
        try await turn()
        #expect(text.selectedRange() == rebuilt && selected(s) != "beta 2")
    }

    @Test func 画像の枠は入れず引用する文字がなければ番号だけを入れる() async throws {
        let s = try await shown(2, { $0 == 1 ? "見て <br> https://example.invalid/a.jpg" : " <br> " }); defer { s.clean() }
        #expect(s.string.contains("\u{FFFC}"))
        try quote(s, 1)
        #expect(message(s) == ">>1\n> 見て\n> https://example.invalid/a.jpg\n", "\(message(s).debugDescription)")
        s.controller.composer.body.string = ""
        s.model.setDraft(Draft(name: "", mail: "", message: ""), for: viewA)
        try quote(s, 2)
        #expect(message(s) == ">>2\n", "\(message(s).debugDescription)")
    }

    @Test func 引用は書きかけの後ろに入り取り消し1回で戻る() async throws {
        let s = try await shown(3, lined); defer { s.clean() }
        s.controller.openCompose()
        let body = s.controller.composer.body
        let undo = try #require(body.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        body.insertText("abc", replacementRange: NSRange(location: 0, length: 0))
        undo.endUndoGrouping()
        undo.beginUndoGrouping()
        try quote(s, 2)
        undo.endUndoGrouping()
        #expect(message(s) == "abc\n>>2\n> 2の一行目\n>\n> 2の二行目 >>1\n")
        undo.undo()
        try await turn()
        #expect(message(s) == "abc" && s.model.draft(for: viewA).message == "abc")
    }

    @Test func 引用の中の番号があってもツリーの返信先は先頭の番号になる() async throws {
        let body: (Int) -> String = { $0 == 3 ? "&gt;&gt;1" : "本文\($0)" }
        let s = try await shown(3, body); defer { s.clean() }
        try quote(s, 3)
        #expect(message(s) == ">>3\n> >>1\n")
        let sent = message(s).replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\n", with: " <br> ")
        s.preferences.showsTree = true
        await s.transport.set(datURL(viewA), dat(4) { $0 == 4 ? sent : body($0) })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 4 }
        let third = try #require(s.controller.cardRect(3)), fourth = try #require(s.controller.cardRect(4))
        #expect(fourth.minX - third.minX == 20)
    }

    @Test func 右クリックは押した位置のレスへの返信を先頭に足す() async throws {
        let s = try await shown(3, { $0 == 3 ? "&gt;&gt;1" : "本文\($0)" }); defer { s.clean() }
        for number in [2, 1, 2] {
            let menu = try rightClick(s, center(s, number))
            #expect(menu.items.first?.title == "このレスに返信" && menu.items[2].isSeparatorItem)
            #expect(menu.items.filter { $0.title == "このレスに返信" }.count == 1)
            #expect(menu.items.contains { $0.action == #selector(NSText.copy(_:)) })
            let item = menu.items[0]
            s.controller.composer.body.string = ""
            s.model.setDraft(Draft(name: "", mail: "", message: ""), for: viewA)
            NSApp.sendAction(try #require(item.action), to: item.target, from: item)
            #expect(message(s) == ">>\(number)\n")
            s.controller.closeCompose()
        }
        // カードの外と `>>1` の上は変えない
        let at = (s.string as NSString).range(of: ">>1")
        let link = try #require(s.controller.rects(at).first)
        for point in [NSPoint(x: 4, y: try center(s, 1).y), NSPoint(x: link.midX, y: link.midY)] {
            #expect(try !rightClick(s, point).items.contains { $0.title == "このレスに返信" })
        }
    }
}
