import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor struct CardTests {
    private static let aa = "　　　　∧＿∧ <br> 　　　（　´∀｀）　＜　オマエモナー <br> 　　　（　　　　） <br> 　　　｜　｜　| <br> 　　　（_＿）＿）"

    private func body(_ number: Int) -> String {
        switch number % 4 {
        case 0: String(repeating: "長い本文です。", count: 40)
        case 1: Self.aa
        case 2: "https://example.com/" + String(repeating: "a", count: 200)
        default: "短い <br> "
        }
    }

    /// カードが自分の文字を全部含み、隣のカードと新着の線に重ならないこと
    private func expectCards(_ s: Screen, count: Int, sourceLocation: SourceLocation = #_sourceLocation) throws {
        var previous: NSRect?
        let string = s.string as NSString
        let line = string.range(of: "ここから新着")
        for number in 1...count {
            let card = try #require(s.controller.cardRect(number), sourceLocation: sourceLocation)
            let range = try #require(s.controller.ranges[number])
            let rects = s.controller.rects(NSRange(location: range.location, length: range.length - 1))
            #expect(!rects.isEmpty, sourceLocation: sourceLocation)
            for rect in rects where rect.width > 0 {
                #expect(card.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(number) \(card) \(rect)",
                        sourceLocation: sourceLocation)
            }
            #expect(card.minX >= 8 && card.maxX <= s.controller.text.bounds.width - 8, "\(card)", sourceLocation: sourceLocation)
            if let previous {
                let gap = card.minY - previous.maxY
                if s.controller.divider == number {
                    for rect in s.controller.rects(line) {
                        #expect(rect.minY > previous.maxY && rect.maxY < card.minY, "\(previous) \(rect) \(card)",
                                sourceLocation: sourceLocation)
                    }
                } else {
                    #expect(abs(gap - 10) < 1.5, "\(number) 間隔 \(gap)", sourceLocation: sourceLocation)
                }
            }
            previous = card
        }
        let first = try #require(s.controller.cardRect(1)), last = try #require(s.controller.cardRect(count))
        #expect(first.minY >= 8 && last.maxY <= s.controller.text.bounds.height - 8, "\(first) \(last)",
                sourceLocation: sourceLocation)
    }

    @Test(arguments: [380, 900]) func カードは文字を全部含み重ならない(width: Int) async throws {
        let s = Screen(); defer { s.clean() }
        s.window.setContentSize(NSSize(width: width, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        await s.transport.set(datURL(viewA), dat(12, body))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 12)
        try expectCards(s, count: 12)
        s.model.markRead(upTo: 6)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 12)
        #expect(s.controller.divider == 7)
        try expectCards(s, count: 12)

        await s.transport.set(datURL(viewA), dat(20, body))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 20 }
        try expectCards(s, count: 20)

        let height = s.controller.text.frame.height
        s.preferences.fontSize = 24
        s.preferences.lineSpacing = .wide
        try await s.wait { s.controller.text.frame.height > height }
        try expectCards(s, count: 20)

        s.window.setContentSize(NSSize(width: width + 60, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        try expectCards(s, count: 20)
    }

    @Test func カードは文字の後ろに描き選んだレスは枠の色を変える() async throws {
        let s = Screen(); defer { s.clean() }
        s.window.appearance = NSAppearance(named: .aqua)
        await s.transport.set(datURL(viewA), dat(3))
        try await s.open(viewA, count: 3)
        let text = s.controller.text
        let first = try #require(s.controller.cardRect(1)), second = try #require(s.controller.cardRect(2))
        func color(_ point: NSPoint) throws -> NSColor {
            let rect = NSRect(x: point.x, y: point.y, width: 1, height: 1)
            let rep = try #require(text.bitmapImageRepForCachingDisplay(in: rect))
            text.cacheDisplay(in: rect, to: rep)
            return try #require(rep.colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
        }
        let inside = NSPoint(x: first.minX + 6, y: first.midY), between = NSPoint(x: first.midX, y: first.maxY + 4)
        #expect(try color(inside).brightnessComponent > 0.99)
        #expect(try color(between).brightnessComponent < 0.97)
        let edge = NSPoint(x: second.minX + 0.5, y: second.midY)
        #expect(try color(edge).saturationComponent < 0.1)
        s.controller.select(post: 2)
        #expect(try color(edge).saturationComponent > 0.3)
        // 文字の上にカードを描くと、本文が見えなくなる
        let body = s.controller.rects((s.string as NSString).range(of: "本文1"))[0]
        let rep = try #require(text.bitmapImageRepForCachingDisplay(in: body))
        text.cacheDisplay(in: body, to: rep)
        #expect((0..<rep.pixelsWide).contains { x in
            (0..<rep.pixelsHigh).contains { (rep.colorAt(x: x, y: $0)?.usingColorSpace(.sRGB)?.brightnessComponent ?? 1) < 0.5 }
        })
    }
}
