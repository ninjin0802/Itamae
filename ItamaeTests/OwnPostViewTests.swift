import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor private final class Box {
    var gap: CGFloat = .infinity
}

@MainActor struct OwnPostViewTests {
    private func shown(_ count: Int, tree: Bool = false, _ body: (Int) -> String = { "本文\($0)" }) async throws -> Screen {
        let s = Screen()
        s.window.appearance = NSAppearance(named: .aqua)
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), dat(count, body))
        try await s.open(viewA, count: count)
        return s
    }

    /// 開いているスレに書き込み、成功の応答が `number` を返す
    private func post(_ s: Screen, as number: Int,
                      beforeReply: @escaping @MainActor @Sendable () async -> Void = {}) async {
        await s.transport.answerPost(resnum: number, beforeReply)
        s.model.sleep = { _ in }
        s.model.setDraft(Draft(name: "", mail: "", message: "書き込み"), for: viewA)
        await s.model.submitDraft()
        #expect(s.model.posting == .idle)
    }

    /// 更新して `count` レスにする
    private func arrive(_ s: Screen, _ count: Int, _ body: (Int) -> String = { "本文\($0)" }) async throws {
        await s.transport.set(datURL(viewA), dat(count, body))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == count }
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
        let body: (Int) -> String = { $0 == 3 ? "&gt;&gt;2" : "本文\($0)" }
        let s = try await shown(2, tree: tree, body); defer { s.clean() }
        #expect(!s.string.contains("自分"))
        await post(s, as: 3)
        try await arrive(s, 3, body)
        #expect(s.string.contains("\n3　自分　名無し"))
        #expect(!s.string.contains("2　自分"))
        #expect(try bar(s, 3) > 0.3)
        #expect(try bar(s, 2) < 0.1)
        let card = try #require(s.controller.cardRect(3))
        #expect(try saturation(s, card.minX + 6, card.midY) < 0.1)

        let rotor = s.controller.text.accessibilityCustomRotors()[0]
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .previous
        #expect(s.controller.rotor(rotor, resultFor: search)?.customLabel?.hasPrefix("3　自分　") == true)
    }

    @Test(arguments: [false, true]) func 表示中のレスに印が付いても読んでいた位置と選んだレスを保つ(tree: Bool) async throws {
        let s = try await shown(40, tree: tree); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        s.controller.select(post: 21)
        // 自分のレスが応答より先に届いた場合。到着の分は別のテストで見るので、印が付く直前の位置と比べる
        let before = Box()
        await post(s, as: 41) {
            try? await self.arrive(s, 42)
            before.gap = s.gap(20)
        }
        try await s.wait { s.string.contains("\n41　自分　") }
        #expect(abs(s.gap(20) - before.gap) < 1)
        #expect(s.controller.selectedPost == 21)
    }

    @Test func 末尾に足すレスにも印を付ける() async throws {
        let s = try await shown(30); defer { s.clean() }
        // まだ届いていない番号を先に覚える
        await post(s, as: 31)
        try await arrive(s, 31)
        #expect(s.string.contains("\n31　自分　"))
    }

    @Test func ポップアップにも出して帯を引く() async throws {
        let body: (Int) -> String = { $0 == 3 ? "&gt;&gt;1-2" : "本文\($0)" }
        let s = try await shown(1, body); defer { s.clean() }
        await post(s, as: 2)
        try await arrive(s, 3, body)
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

    @Test func 右クリックは標準のメニューのまま() async throws {
        let s = try await shown(1); defer { s.clean() }
        await post(s, as: 2)
        try await arrive(s, 2)
        let text = s.controller.text
        for number in [1, 2] {
            let card = try #require(s.controller.cardRect(number))
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: text.convert(NSPoint(x: card.midX, y: card.midY), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 1, pressure: 1))
            let menu = try #require(text.menu(for: event))
            #expect(menu.items.contains { $0.action == #selector(NSText.copy(_:)) })
            #expect(!menu.items.contains { $0.title.contains("自分") })
        }
    }
}
