import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 30 は 2 への返信で、ツリーでは 2 の下へ入る。41 から後が、追いかけ始めてから届く分
private func body(_ number: Int) -> String {
    [30: "&gt;&gt;2 返信",
     41: "&gt;&gt;2 四十一の本文", 42: "&gt;&gt;999 相手がない", 43: "&gt;&gt;5 NG の相手", 44: "&gt;&gt;6 本文が空の相手",
     45: "&gt;&gt;1-3 範囲<br>&gt;&gt;7 長い相手", 6: "",
     7: "長い一行。" + String(repeating: "折り返さずに切る。", count: 20) + "<br>二行目"][number]
        ?? "本文\(number) <br> 2行目"
}

@MainActor struct TreeFollowTests {
    private func following(_ count: Int = 40) async throws -> Screen {
        let s = Screen()
        s.preferences.showsTree = true
        s.controller.reducesMotion = { true }
        await s.transport.set(datURL(viewA), dat(count, body))
        try await s.open(viewA, count: count)
        s.controller.follow()
        return s
    }

    private func arrive(_ s: Screen, _ count: Int) async throws {
        await s.transport.set(datURL(viewA), dat(count, body))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == count }
    }

    private func bottom(_ s: Screen) -> CGFloat { s.controller.text.frame.height - s.height }

    /// 添えた行。なければ nil
    private func source(_ s: Screen, _ number: Int) -> String? {
        let range = s.controller.ranges[number]!
        guard s.controller.text.textStorage!.attribute(.postSource, at: range.location, effectiveRange: nil) != nil
        else { return nil }
        let string = s.string as NSString
        return string.substring(with: string.paragraphRange(for: NSRange(location: range.location, length: 0)))
    }

    @Test func ツリーのまま届いた順に下へ足し毎回末尾へ移る() async throws {
        let s = try await following(); defer { s.clean() }
        #expect(s.controller.isFollowing && Array(s.controller.order.prefix(3)) == [1, 2, 30])
        #expect(!s.string.contains("新着順") && s.y == bottom(s))
        for count in [41, 43, 45] {
            try await arrive(s, count)
            #expect(Array(s.controller.order.suffix(count - 40)) == Array(41...count) && s.y == bottom(s))
        }
        #expect(s.string.components(separatedBy: "ここから新着順\n").count == 2 && s.controller.divider == nil)
        let line = (s.string as NSString).range(of: "ここから新着順\n")
        #expect(NSMaxRange(line) == s.controller.ranges[41]!.location)
        #expect(s.controller.cardRect(41)!.minX == s.controller.cardRect(1)!.minX)
        #expect(s.controller.cardRect(30)!.minX > s.controller.cardRect(2)!.minX)
    }

    @Test func 返信には元のレスの1行目を添え相手がなければ添えない() async throws {
        let s = try await following(); defer { s.clean() }
        await s.model.addNG(NGEntry(.word, "本文5"), confirm: { _ in true })
        try await arrive(s, 45)
        #expect(source(s, 41) == "↳ >>2 本文2\n")
        #expect(source(s, 42) == nil && source(s, 43) == nil && source(s, 44) == nil && source(s, 30) == nil)
        #expect(source(s, 45)?.hasPrefix("↳ >>7 長い一行。") == true && source(s, 45)?.contains("二行目") == false)
        // 入りきらない行は折り返さない
        let range = s.controller.ranges[45]!
        let first = (s.string as NSString).paragraphRange(for: NSRange(location: range.location, length: 0))
        let tops = Set(s.controller.rects(NSRange(location: first.location, length: first.length - 1)).map(\.minY))
        #expect(tops.count == 1, "\(tops)")
    }

    @Test func 添えた行は検索と引用とコピーとNGの文字に含めない() async throws {
        let s = try await following(); defer { s.clean() }
        try await arrive(s, 41)
        s.controller.find.open()
        s.controller.find.field.stringValue = "本文2"
        s.controller.find.search()
        // 2 の本文と、20 番台の 10 件
        #expect(s.controller.find.count.stringValue.hasSuffix("/11"), "\(s.controller.find.count.stringValue)")
        s.controller.find.close()

        let range = s.controller.ranges[41]!
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        s.controller.text.setSelectedRange(range)
        #expect(s.controller.text.writeSelection(to: pasteboard, types: s.controller.text.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string)?.hasPrefix("41　") == true)

        let rotor = s.controller.text.accessibilityCustomRotors()[0]
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .previous
        #expect(s.controller.rotor(rotor, resultFor: search)?.customLabel?.hasPrefix("41　") == true)

        func menu(_ word: String) -> NSMenu {
            let menu = NSMenu()
            s.controller.text.setSelectedRange((s.string as NSString).range(of: word, range: range))
            _ = s.controller.text.menu(for: NSEvent.mouseEvent(with: .rightMouseDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: s.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            s.controller.text.extendMenu(menu, .zero)
            return menu
        }
        func offers(_ word: String) -> Bool { menu(word).items.contains { $0.title == "選んだ文字を NG にする" } }
        #expect(offers("四十一"))
        // 添えた行と見出しは、本文ではない
        #expect(!offers("本文2") && !offers("名無し"))
    }

    @Test func 上へ動かして外れても並びを保ちもう一度押すと続きから追いかける() async throws {
        let s = try await following(); defer { s.clean() }
        try await arrive(s, 41)
        s.controller.page(-1)
        #expect(!s.controller.isFollowing)
        let y = s.y
        try await arrive(s, 43)
        #expect(Array(s.controller.order.suffix(3)) == [41, 42, 43] && abs(s.y - y) < 1)
        s.controller.follow()
        try await arrive(s, 45)
        #expect(Array(s.controller.order.suffix(5)) == Array(41...45) && s.y == bottom(s))
    }

    @Test func 幅の変更とNGの登録で組み直しても並びを保つ() async throws {
        let s = try await following(); defer { s.clean() }
        try await arrive(s, 45)
        s.window.setContentSize(NSSize(width: 330, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        #expect(Array(s.controller.order.suffix(5)) == Array(41...45) && source(s, 41) != nil)
        await s.model.addNG(NGEntry(.word, "本文2"), confirm: { _ in true })
        try await s.wait { s.string.contains("NG（") }
        #expect(Array(s.controller.order.suffix(5)) == Array(41...45) && source(s, 41) == nil)
        #expect(s.string.components(separatedBy: "ここから新着順\n").count == 2)
    }

    @Test func 入れ直すと添えた行が消えても見出しを動かさない() async throws {
        let s = try await following(); defer { s.clean() }
        try await arrive(s, 60)
        func head() -> CGFloat {
            let at = (s.string as NSString).range(of: "\n41　").location + 1
            return s.controller.rects(NSRange(location: at, length: 1))[0].minY - s.y
        }
        // 添えた行が画面の上へ出て、見出しが先頭にある位置
        s.scroll(to: 0)
        s.scroll(to: head() - 3)
        s.controller.stopFollowing()
        s.controller.untail()
        #expect(source(s, 41) == nil && abs(head() - 3) < 1, "\(head())")
    }

    @Test func 既読と次の新着は下に並べたレスでも進む() async throws {
        let s = try await following(); defer { s.clean() }
        s.controller.readWait = {}
        s.model.markRead(upTo: 40)
        s.scroll(to: 0)
        var y: CGFloat = 0
        while y < s.controller.text.frame.height {
            s.scroll(to: min(y, bottom(s)))
            await s.controller.readTask?.value
            y += s.height * 0.8
        }
        s.scroll(to: bottom(s))
        try await arrive(s, 45)
        try await s.wait { s.model.unread(ThreadSummary(id: viewA, title: "", count: 45)) == 0 }
        #expect(s.controller.hasNewPosts)
        s.scroll(to: 0)
        s.controller.jumpToFirstUnread()
        #expect(s.gap(41) > 0 && s.gap(41) < 30, "\(s.gap(41))")
    }
}
