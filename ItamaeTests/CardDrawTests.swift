import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor struct CardDrawTests {
    /// `rect`（本文の座標）だけを描いたときに、`x` の列のまん中の点が塗られるか
    private func paints(_ s: Screen, _ rect: NSRect, x: CGFloat) -> Bool {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(rect.width), pixelsHigh: Int(rect.height),
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        context.translateBy(x: 0, y: rect.height)
        context.scaleBy(x: 1, y: -1)
        context.translateBy(x: -rect.minX, y: -rect.minY)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        s.controller.text.drawCards(rect)
        return bitmap.colorAt(x: Int(x - rect.minX), y: Int(rect.height / 2))!.alphaComponent > 0.5
    }

    // 画面の外の配置は描くときに残っていないことがあり、そのときもカードを描く
    @Test(arguments: [false, true]) func 配置が捨てられていても細い範囲の描き直しでカードが抜けない(tree: Bool) async throws {
        let s = Screen(); defer { s.clean() }
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), dat(60) { $0 % 3 == 0 ? "&gt;&gt;\($0 - 1) 返信 <br> 2行目" : "本文\($0)" })
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 60)
        s.model.markRead(upTo: 30)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 60)
        s.controller.select(post: 41)

        func check() throws {
            let cards = try (1...60).map { try #require(s.controller.cardRect($0)) }
            let layout = try #require(s.controller.text.textLayoutManager)
            layout.invalidateLayout(for: layout.documentRange)
            for (index, card) in cards.enumerated() {
                for y in stride(from: card.minY + 3, to: card.maxY - 13, by: 7) {
                    let strip = NSRect(x: 0, y: y, width: s.controller.text.frame.width, height: 10)
                    #expect(paints(s, strip, x: card.minX + 6), "\(index + 1) \(y - card.minY)")
                }
            }
        }
        try check()
        // 幅を変えた後は、新しい位置に描く
        s.window.setContentSize(NSSize(width: 420, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        try check()
    }
}
