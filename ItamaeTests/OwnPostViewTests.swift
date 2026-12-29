import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor struct OwnPostViewTests {
    private func shown(_ count: Int = 40, tree: Bool = false, _ body: (Int) -> String = { "本文\($0)" }) async throws -> Screen {
        let s = Screen()
        s.window.appearance = NSAppearance(named: .aqua)
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), dat(count, body))
        try await s.open(viewA, count: count)
        return s
    }

    /// 本文の座標の1点の色の鮮やかさ
    private func saturation(_ s: Screen, _ x: CGFloat, _ y: CGFloat) throws -> CGFloat {
        let rect = NSRect(x: x, y: y, width: 1, height: 1)
        let rep = try #require(s.controller.text.bitmapImageRepForCachingDisplay(in: rect))
        s.controller.text.cacheDisplay(in: rect, to: rep)
        return try #require(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB)).saturationComponent
    }

    private func bar(_ s: Screen, _ number: Int) throws -> CGFloat {
        let card = try #require(s.controller.cardRect(number))
        return try saturation(s, card.minX + 1.5, card.midY)
    }

    @Test(arguments: [false, true]) func 番号の後に自分と付けて左端に帯を引く(tree: Bool) async throws {
        let s = try await shown(3, tree: tree) { $0 == 3 ? "&gt;&gt;2" : "本文\($0)" }; defer { s.clean() }
        #expect(!s.string.contains("自分"))
        s.model.toggleOwn(3)
        try await s.wait { s.string.contains("\n3　自分　名無し") }
        #expect(!s.string.contains("2　自分"))
        #expect(try bar(s, 3) > 0.3)
        #expect(try bar(s, 2) < 0.1)
        let card = try #require(s.controller.cardRect(3))
        #expect(try saturation(s, card.minX + 6, card.midY) < 0.1)

        let rotor = s.controller.text.accessibilityCustomRotors()[0]
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .previous
        #expect(s.controller.rotor(rotor, resultFor: search)?.customLabel?.hasPrefix("3　自分　") == true)

        s.model.toggleOwn(3)
        try await s.wait { !s.string.contains("自分") }
        #expect(try bar(s, 3) < 0.1)
    }

    @Test(arguments: [false, true]) func 印を変えても読んでいた位置と選んだレスを保つ(tree: Bool) async throws {
        let s = try await shown(tree: tree); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        s.controller.select(post: 21)
        for number in [20, 2] {
            s.model.toggleOwn(number)
            try await s.wait { s.string.contains("\n\(number)　自分　") }
            #expect(abs(s.gap(20) - 5) < 1)
            #expect(s.controller.selectedPost == 21)
        }
    }

    @Test func 末尾に足すレスにも印を付ける() async throws {
        let s = try await shown(30); defer { s.clean() }
        // まだ届いていない番号を先に覚える
        s.model.toggleOwn(31)
        await s.transport.set(datURL(viewA), dat(31))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 31 }
        #expect(s.string.contains("\n31　自分　"))
    }

    @Test func ポップアップにも出して帯を引く() async throws {
        let s = try await shown(3) { $0 == 3 ? "&gt;&gt;1-2" : "本文\($0)" }; defer { s.clean() }
        s.model.toggleOwn(2)
        try await s.wait { s.string.contains("2　自分　") }
        s.controller.select(post: 3)
        s.controller.showReferences()
        let popover = try #require(s.controller.popover)
        #expect(popover.label.stringValue.contains("2　自分　") && !popover.label.stringValue.contains("1　自分"))
        #expect(popover.bars.count == 1)
        let bar = try #require(popover.bars.first)
        // 帯は2つ目のレスの側（下）にある
        #expect(bar.frame.width == 3 && bar.frame.minY > popover.label.frame.minY + 10)
        #expect(bar.frame.maxY <= popover.label.frame.maxY + 1)
    }

    @Test func 右クリックでレスの上だけに付け外しを出す() async throws {
        let s = try await shown(3); defer { s.clean() }
        let text = s.controller.text
        func menu(at point: NSPoint) throws -> NSMenu {
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: text.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: s.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            return try #require(text.menu(for: event))
        }
        func own(_ menu: NSMenu) -> [NSMenuItem] { menu.items.filter { $0.title.hasPrefix("自分のレス") } }
        let card = try #require(s.controller.cardRect(2))
        // 文字のないカードの右端でも、そのレスが対象
        let inside = NSPoint(x: card.maxX - 4, y: card.maxY - 4)

        let first = try menu(at: inside)
        #expect(own(first).map(\.title) == ["自分のレスにする"])
        #expect(first.items.contains { $0.action == #selector(NSText.copy(_:)) })
        let item = try #require(own(first).first)
        #expect(NSApp.sendAction(item.action!, to: item.target, from: item))
        #expect(s.model.ownPosts == [2])
        try await s.wait { s.string.contains("2　自分　") }

        let second = try #require(s.controller.cardRect(2))
        #expect(own(try menu(at: NSPoint(x: second.midX, y: second.midY))).map(\.title) == ["自分のレスから外す"])
        // カードの間、左の余白、末尾より下はレスの外
        let last = try #require(s.controller.cardRect(3))
        for point in [NSPoint(x: second.midX, y: second.maxY + 5), NSPoint(x: 4, y: second.midY),
                      NSPoint(x: second.midX, y: last.maxY + 20)] {
            #expect(own(try menu(at: point)).isEmpty, "\(point)")
        }
    }
}
