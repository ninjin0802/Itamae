import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// レス `number` の ID は idN（偶数は even）、名前は 3 の倍数だけ 太郎
private func ngDat(_ count: Int, _ body: (Int) -> String = { "本文\($0)" }) -> String {
    (1...count).map {
        "\($0 % 3 == 0 ? "太郎" : "名無し")<><>2026/12/29 ID:\($0 % 2 == 0 ? "even" : "id\($0)")<> \(body($0)) <>\($0 == 1 ? "題" : "")\n"
    }.joined()
}

@MainActor struct NGViewTests {
    private func shown(_ count: Int, tree: Bool = false, _ body: (Int) -> String = { "本文\($0)" }) async throws -> Screen {
        let s = Screen()
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), ngDat(count, body))
        try await s.open(viewA, count: count)
        return s
    }

    private func menu(_ s: Screen, _ number: Int, selecting found: String? = nil) throws -> NSMenu {
        let text = s.controller.text
        if let found { text.setSelectedRange((s.string as NSString).range(of: found)) }
        let card = try #require(s.controller.cardRect(number))
        let event = try #require(NSEvent.mouseEvent(
            with: .rightMouseDown, location: text.convert(NSPoint(x: card.maxX - 4, y: card.midY), to: nil),
            modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber, context: nil, eventNumber: 0,
            clickCount: 1, pressure: 1))
        return try #require(text.menu(for: event))
    }

    @Test func 返信できないときもNGの項目は選べて返信の後に並ぶ() async throws {
        let s = try await shown(3)
        let items = try menu(s, 1).items
        #expect(items.prefix(8).map(\.title) == ["このレスに返信", "引用して返信", "", "この ID を NG にする", "この名前を NG にする",
                                                  "", "アスキーアートとして表示", ""])
        // 変換中は返信できない
        s.controller.composer.body.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0),
                                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!s.controller.validateMenuItem(items[0]) && s.controller.validateMenuItem(items[3]))
    }

    private func ngTitles(_ menu: NSMenu) -> [String] { menu.items.map(\.title).filter { $0.contains("NG") } }

    private func choose(_ menu: NSMenu, _ title: String) throws {
        let item = try #require(menu.items.first { $0.title == title })
        #expect(NSApp.sendAction(try #require(item.action), to: item.target, from: item))
    }

    private func attribute(_ s: Screen, _ key: NSAttributedString.Key, _ found: String) -> Any? {
        let at = (s.string as NSString).range(of: found).location
        return s.controller.text.textStorage!.attribute(key, at: at, effectiveRange: nil)
    }

    @Test func 当てはまるレスは1行に畳み表示を押した1件だけを見せる() async throws {
        let s = try await shown(4); defer { s.clean() }
        s.model.addNG(NGEntry(.id, "even"))
        try await s.wait { !s.string.contains("本文2") }
        #expect(s.string.contains("\n2　NG（ID）　表示\n3　") && s.string.hasSuffix("\n4　NG（ID）　表示\n"))
        #expect(s.controller.ranges.count == 4)
        #expect(attribute(s, .postNumber, "2　NG") as? Int == 2)

        // 見つからない位置を読むと例外で固まるので、先に確かめる
        try #require(s.string.contains("表示"))
        let at = (s.string as NSString).range(of: "表示").location
        _ = s.controller.textView(s.controller.text, clickedOnLink: "表示", at: at)
        try await s.wait { s.string.contains("本文2") }
        #expect(!s.string.contains("本文4"))

        // 開き直すと畳んだ形に戻る
        await s.transport.set(datURL(viewB), dat(1))
        try await s.open(viewB, count: 1)
        try await s.open(viewA, count: 4)
        try await s.wait { s.string.contains("\n2　NG（ID）　表示\n") }
        #expect(!s.string.contains("本文2"))

        s.model.removeNG(NGEntry(.id, "even"))
        try await s.wait { s.string.contains("本文2") && s.string.contains("本文4") }
    }

    @Test func 右クリックでIDと名前と選んだ文字を登録する() async throws {
        let s = try await shown(4); defer { s.clean() }
        #expect(ngTitles(try menu(s, 1)) == ["この ID を NG にする", "この名前を NG にする"])
        // メニューを作り直しても増えない
        #expect(ngTitles(try menu(s, 1)).count == 2)
        #expect(try menu(s, 1).items.contains { $0.action == #selector(NSText.copy(_:)) })

        try choose(try menu(s, 3), "この名前を NG にする")
        try await s.wait { s.string.contains("\n3　NG（名前）　表示\n") }
        #expect(s.model.ngEntries == [NGEntry(.name, "太郎")])
        // 登録済みの項目は出さない
        #expect(ngTitles(try menu(s, 3)) == ["この ID を NG にする"])

        try choose(try menu(s, 1, selecting: "本文1"), "選んだ文字を NG にする")
        try await s.wait { s.string.hasPrefix("1　NG（語句）　表示\n") }
        #expect(s.model.ngEntries.last == NGEntry(.word, "本文1"))
    }

    @Test func 見出しや複数のレスにまたがる選択と空白は語句にしない() async throws {
        let s = try await shown(2, { "本文\($0)　　" }); defer { s.clean() }
        #expect(!ngTitles(try menu(s, 1, selecting: "名無し")).contains("選んだ文字を NG にする"))
        #expect(!ngTitles(try menu(s, 1, selecting: "　　")).contains("選んだ文字を NG にする"))
        let from = (s.string as NSString).range(of: "本文1")
        let to = (s.string as NSString).range(of: "本文2")
        s.controller.text.setSelectedRange(NSUnionRange(from, to))
        #expect(!ngTitles(try menu(s, 1)).contains("選んだ文字を NG にする"))
        s.model.addNG(NGEntry(.word, " 　"))
        #expect(s.model.ngEntries.isEmpty)
    }

    @Test func 半分より多い名前は隠れる件数を示して確かめる() async throws {
        let s = try await shown(6); defer { s.clean() }
        var asked = ""
        var answer = false
        s.controller.confirm = { asked = $0.informativeText; return answer }
        try choose(try menu(s, 1), "この名前を NG にする")
        try await s.wait { !asked.isEmpty }
        #expect(asked.contains("4 件"))
        #expect(s.model.ngEntries.isEmpty)
        answer = true
        try choose(try menu(s, 1), "この名前を NG にする")
        try await s.wait { s.model.ngEntries == [NGEntry(.name, "名無し")] }
        // 半分より少ない名前は確かめない
        asked = ""
        try choose(try menu(s, 3), "この名前を NG にする")
        try await s.wait { s.model.ngEntries.count == 2 }
        #expect(asked.isEmpty)
    }

    @Test(arguments: [false, true]) func 完全に隠しても番号を詰めず返信の並びと字下げを保つ(tree: Bool) async throws {
        let s = try await shown(4, tree: tree) { $0 == 3 ? "&gt;&gt;2" : "本文\($0)" }; defer { s.clean() }
        s.preferences.hidesNG = true
        s.model.addNG(NGEntry(.word, "本文2"))
        try await s.wait { !s.string.contains("本文2") }
        #expect(!s.string.contains("NG（") && s.controller.ranges[2] == nil && s.controller.ranges.count == 3)
        #expect(s.string.contains("\n4　") && s.string.contains("\n3　太郎"))
        let indent = (attribute(s, .paragraphStyle, "3　太郎") as? NSParagraphStyle)?.headIndent
        #expect(indent == (tree ? 20 : 0))
        s.preferences.hidesNG = false
        try await s.wait { s.string.contains("2　NG（語句）") }
    }

    @Test func 全部隠しても崩れず高さが増え続けない() async throws {
        let s = try await shown(4); defer { s.clean() }
        s.preferences.hidesNG = true
        s.model.addNG(NGEntry(.word, "本文"))
        try await s.wait { s.controller.ranges.isEmpty }
        for _ in 0..<5 {
            s.controller.text.needsLayout = true
            s.window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(s.controller.text.frame.height <= s.height + 1)
    }

    @Test(arguments: [false, true]) func ポップアップでも畳み自分のレスは隠さない(hides: Bool) async throws {
        let s = try await shown(3) { $0 == 3 ? "&gt;&gt;1-2" : "本文\($0)" }; defer { s.clean() }
        s.preferences.hidesNG = hides
        s.model.addNG(NGEntry(.word, "本文2"))
        try await s.wait { !s.string.contains("本文2") }
        s.controller.select(post: 3)
        s.controller.showReferences()
        let label = try #require(s.controller.popover).label.stringValue
        #expect(label.contains("本文1") && label.contains("2　NG（語句）") && !label.contains("本文2"))
        #expect(!label.contains("表示"))
    }

    @Test(arguments: [false, true]) func 登録しても読んでいた位置を保つ(hides: Bool) async throws {
        let s = try await shown(60); defer { s.clean() }
        s.preferences.hidesNG = hides
        s.scroll(to: s.controller.top(of: 30)! - 5)
        let before = s.gap(33)
        // 上のレスを隠す
        s.model.addNG(NGEntry(.id, "id11"))
        s.model.addNG(NGEntry(.id, "id29"))
        try await s.wait { !s.string.contains("本文29") }
        #expect(abs(s.gap(30) - 5) < 1 && abs(s.gap(33) - before) < 1)
        // いちばん上に出ているレスを隠す。畳めばそのレス、完全に隠せば次のレスを基準にする
        s.scroll(to: s.controller.top(of: 31)!)
        let number = hides ? 32 : 31
        let top = s.gap(number)
        s.model.addNG(NGEntry(.word, "本文31"))
        try await s.wait { !s.string.contains("本文31") }
        #expect(abs(s.gap(number) - top) < 1)
    }

    /// `number` の `offset` だけ先を見た状態で別のタブへ移り、NG を足して戻る
    private func returned(_ s: Screen, _ number: Int, offset: CGFloat, ng: NGEntry, count: Int) async throws {
        s.scroll(to: try #require(s.controller.top(of: number)) + offset)
        await s.transport.set(datURL(viewB), dat(2))
        await s.model.open(viewB, host: host, newTab: true)
        try await s.wait { s.controller.ranges.count == 2 }
        s.model.addNG(ng)
        try await s.wait { s.model.ngEntries.contains(ng) }
        await s.model.selectTab(0)
        try await s.wait { s.controller.ranges.count == count }
    }

    @Test func タブへ戻ると隠れたレスの次に残るレスを出す() async throws {
        let s = try await shown(60); defer { s.clean() }
        s.preferences.hidesNG = true
        try await returned(s, 31, offset: 5, ng: NGEntry(.id, "id31"), count: 59)
        try await s.wait { (0..<20).contains(s.gap(32)) }
    }

    @Test func タブへ戻って後ろが全部隠れていれば前の最後のレスを出す() async throws {
        let s = try await shown(60) { $0 >= 40 ? "隠す" : "本文\($0)" }; defer { s.clean() }
        s.preferences.hidesNG = true
        try await returned(s, 45, offset: 5, ng: NGEntry(.word, "隠す"), count: 39)
        try await s.wait { s.controller.cardRect(39)?.intersects(s.controller.scroll.contentView.bounds) == true }
    }

    @Test func タブへ戻って畳まれた長いレスは頭に合わせる() async throws {
        let long = String(repeating: "長い<br>", count: 40)
        let s = try await shown(60) { $0 == 31 ? long : "本文\($0)" }; defer { s.clean() }
        try await returned(s, 31, offset: 300, ng: NGEntry(.id, "id31"), count: 60)
        try await s.wait { (0..<20).contains(s.gap(31)) }
    }

    @Test func 完全に隠した末尾のレスは直前まで読めば既読になる() async throws {
        let s = Screen(); defer { s.clean() }
        s.preferences.hidesNG = true
        s.model.addNG(NGEntry(.word, "隠す"))
        s.controller.readWait = {}
        await s.transport.set(datURL(viewA), ngDat(40) { $0 > 38 ? "隠す" : "本文\($0)" })
        await s.model.open(viewA, host: host)
        try await s.wait { s.controller.ranges.count == 38 }
        s.controller.jumpToEnd()
        try await s.wait { s.readUpTo == 40 }
    }

    @Test func 新着が全部隠れていれば末尾から見せる() async throws {
        let s = Screen(); defer { s.clean() }
        s.preferences.hidesNG = true
        s.model.addNG(NGEntry(.word, "隠す"))
        await s.transport.set(datURL(viewA), ngDat(40))
        await s.transport.set(datURL(viewB), dat(1))
        try await s.open(viewA, count: 40)
        s.model.markRead(upTo: 40)
        try await s.open(viewB, count: 1)
        await s.transport.set(datURL(viewA), ngDat(42) { $0 > 40 ? "隠す" : "本文\($0)" })
        s.now += 11
        await s.model.open(viewA, host: host)
        try await s.wait { s.model.thread?.posts.count == 42 && s.controller.ranges.count == 40 }
        #expect(!s.string.contains("ここから新着"))
        #expect(s.y > 0)
    }

    @Test func 更新で届いたレスにも当てはめ隠れたレスの画像は枠を作らない() async throws {
        let body: (Int) -> String = { "隠す https://i.imgur.com/a\($0).jpg" }
        let s = try await shown(1); defer { s.clean() }
        s.model.addNG(NGEntry(.word, "隠す"))
        await s.transport.set(datURL(viewA), ngDat(2) { $0 == 2 ? body(2) : "本文1" })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.string.contains("\n2　NG（語句）　表示\n") }
        #expect(!s.string.contains("\u{FFFC}") && s.controller.media.allViews.isEmpty)
        s.model.removeNG(NGEntry(.word, "隠す"))
        try await s.wait { s.string.contains("\u{FFFC}") && !s.controller.media.allViews.isEmpty }
        s.model.addNG(NGEntry(.word, "隠す"))
        try await s.wait { !s.string.contains("\u{FFFC}") }
        #expect(s.controller.media.allViews.isEmpty)
    }

    @Test func 設定のNGのタブで一覧を見て足して消す() async throws {
        let s = Screen(); defer { s.clean() }
        let c = SettingsWindowController(model: s.model, preferences: s.preferences,
                                         cookies: URLSessionConfiguration.ephemeral.httpCookieStorage!)
        #expect(c.tabs.tabViewItems.map(\.label).contains("NG"))
        let ng = c.ng
        func type(_ text: String, kind: Int) {
            ng.kind.selectItem(at: kind)
            ng.field.stringValue = text
            ng.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: ng.field))
        }
        #expect(!ng.add.isEnabled && !ng.remove.isEnabled)
        type("　 ", kind: 2)
        #expect(!ng.add.isEnabled)
        type("abc", kind: 0)
        ng.add.performClick(nil)
        try await s.wait { s.model.ngEntries == [NGEntry(.id, "abc")] && ng.field.stringValue.isEmpty }
        type("語", kind: 2)
        ng.add.performClick(nil)
        try await s.wait { ng.table.numberOfRows == 2 }
        #expect(ng.text(row: 0, column: 0) == "ID" && ng.text(row: 1, column: 1) == "語")

        ng.table.selectRowIndexes([0], byExtendingSelection: false)
        ng.tableViewSelectionDidChange(Notification(name: NSTableView.selectionDidChangeNotification, object: ng.table))
        ng.remove.performClick(nil)
        try await s.wait { s.model.ngEntries == [NGEntry(.word, "語")] && ng.table.numberOfRows == 1 }

        #expect(ng.hiding.titleOfSelectedItem == "1行に畳む")
        ng.hiding.selectItem(at: 1)
        ng.hiding.sendAction(ng.hiding.action, to: ng.hiding.target)
        #expect(s.preferences.hidesNG)
        c.reset.performClick(nil)
        #expect(!s.preferences.hidesNG && s.model.ngEntries.count == 1)
        try await s.wait { ng.hiding.indexOfSelectedItem == 0 }
    }

    @Test func 登録はstate_jsonに残る() async throws {
        let s = Screen(); defer { s.clean() }
        s.model.addNG(NGEntry(.id, "abc"))
        s.model.addNG(NGEntry(.id, "abc"))
        s.model.flush()
        let other = AppModel(directory: s.folder, transport: s.transport, preferences: s.preferences, version: "0.1.0",
                             now: { Date() })
        #expect(other.ngEntries == [NGEntry(.id, "abc")])
    }
}

@MainActor struct ComposeSwitchTests {
    @Test func 変換中にスレが切り替わっても打った文字は元のスレの下書きに残る() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(3))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 3)
        s.controller.openCompose()
        let composer = s.controller.composer
        composer.body.setMarkedText("あ", selectedRange: NSRange(location: 1, length: 0),
                                    replacementRange: NSRange(location: NSNotFound, length: 0))
        try await s.open(viewB, count: 2)
        try await s.wait { composer.body.string.isEmpty }
        #expect(s.model.draft(for: viewA).message == "あ" && !composer.body.hasMarkedText())
        #expect(s.model.draft(for: viewB).message == "")
    }
}
