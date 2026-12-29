import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 画面の外に置いて、描画と画面の配置が実際に回るウインドウで確かめる
@MainActor @Suite struct CardDrawTests {
    func shown(windowClass: NSWindow.Type = NSWindow.self) -> Screen {
        let s = Screen(windowClass: windowClass)
        s.window.styleMask = [.borderless]
        s.window.setFrame(NSRect(x: -30000, y: -30000, width: 640, height: 800), display: false)
        s.window.appearance = NSAppearance(named: .aqua)
        s.window.orderFrontRegardless()
        s.controller.view.layoutSubtreeIfNeeded()
        return s
    }

    /// 長さのまちまちなレス。見積もりの高さが実際と大きくずれる
    func thread(_ count: Int, first: String = "本文1") -> String {
        dat(count) { number in
            if number == 1 { return first }
            let long = String(repeating: "長い本文を折り返させて、見積もりと実際の高さをずらします。", count: number * 7 % 11 + 1)
            return number % 9 == 0 ? Array(repeating: long, count: 6).joined(separator: " <br> ")
                : number % 3 == 0 ? "&gt;&gt;\(number - 1) \(long)" : "本文\(number)"
        }
    }

    /// 画面に出ているレイヤーをそのまま写し、文字のある行と、そのうちカードの外（地の色）の行を数える
    func rows(_ s: Screen) -> (stray: Int, text: Int) {
        let view = s.controller.scroll.contentView
        let width = Int(view.bounds.width), height = Int(view.bounds.height)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                      bytesPerRow: 0, bitsPerPixel: 0)!
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        let layer = view.layer!
        if layer.contentsAreFlipped() {
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: 1, y: -1)
        }
        context.translateBy(x: -layer.bounds.minX, y: -layer.bounds.minY)
        layer.render(in: context)
        let data = bitmap.bitmapData!
        var stray = 0, text = 0
        for y in 0..<height {
            func red(_ x: Int) -> Int { Int(data[y * bitmap.bytesPerRow + x * 4]) }
            // 青い選択の枠は文字に数えない
            func isInk(_ x: Int) -> Bool { red(x) < 150 && data[y * bitmap.bytesPerRow + x * 4 + 2] < 150 }
            guard (28..<width - 28).contains(where: isInk) else { continue }
            text += 1
            // 右端から 16 はカードの内側の余白。地の色（241）ならカードがない
            if red(width - 16) < 250 { stray += 1 }
        }
        return (stray, text)
    }

    func wheel(_ s: Screen, _ delta: Int32) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)!
        s.controller.scroll.scrollWheel(with: NSEvent(cgEvent: event)!)
    }

    private func expectAligned(_ s: Screen, _ tag: String) async throws {
        try await settle(s)
        let found = rows(s)
        #expect(found.stray == 0 && found.text > 0, "\(tag) y=\(s.y) \(found)")
    }

    @Test(arguments: [false, true]) func スレを切り替えて大きく送っても文字はカードの中(tree: Bool) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), thread(300))
        await s.transport.set(datURL(viewB), thread(125))
        try await s.open(viewA, count: 300)
        try await s.open(viewB, count: 125)
        try await expectAligned(s, "開いた直後")
        for _ in 0..<50 {
            wheel(s, -101)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await expectAligned(s, "大きく送った後")
        for step in 0..<12 {
            wheel(s, step < 6 ? -137 : 731)
            try await expectAligned(s, "少しずつ \(step)")
        }
        s.controller.select(post: 40)
        try await expectAligned(s, "選んで移った後")
        s.window.setContentSize(NSSize(width: 460, height: 700))
        s.controller.view.layoutSubtreeIfNeeded()
        try await expectAligned(s, "幅を変えた後")
        s.scroll(to: s.controller.text.frame.height - s.height)
        try await expectAligned(s, "末尾")
        // 末尾が切れていない
        let content = try #require(s.controller.text.subviews.first { "\(type(of: $0))" == "_NSTextContentView" })
        #expect((content.subviews.map(\.frame.maxY).max() ?? 0) <= s.controller.text.frame.height)
    }

    // TextKit は画面の外の配置を捨てることがあり、そのときも移れるようにする
    @Test func 画面の外の配置が捨てられていても移れる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(200) { $0 == 1 ? "&gt;&gt;150" : "本文\($0)" })
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 200)
        s.model.markRead(upTo: 100)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 200)
        let layout = try #require(s.controller.text.textLayoutManager)
        func forget() {
            s.scroll(to: 0)
            layout.invalidateLayout(for: layout.documentRange)
        }
        forget()
        s.controller.select(post: 150)
        #expect(abs(s.gap(150) - 18) < 1, "\(s.gap(150))")
        forget()
        s.click(">>150")
        #expect(abs(s.gap(150) - 18) < 1, "\(s.gap(150))")
        forget()
        s.controller.jumpToFirstUnread()
        #expect(s.gap(101) > 0 && s.gap(101) < s.height / 2, "\(s.gap(101))")
    }
}
