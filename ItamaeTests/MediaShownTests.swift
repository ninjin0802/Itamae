import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 画面の外に置いて、画面の配置を TextKit に任せるウインドウで、枠が出ることを確かめる。
/// テストから配置を呼ぶと、置き忘れが隠れる。`FakeMedia` を共有するので、`MediaTests` と1つずつ動かす
extension MediaTests {
    private var image: String { "https://i.imgur.com/img1000.jpeg" }

    private func shown() -> Screen {
        let s = Screen()
        s.window.styleMask = [.borderless]
        s.window.setFrame(NSRect(x: -30000, y: -30000, width: 768, height: 860), display: false)
        s.window.orderFrontRegardless()
        s.controller.view.layoutSubtreeIfNeeded()
        FakeMedia.reset([image: .init(body: png(40, 20))])
        s.controller.media.loader = MediaLoader(configuration: FakeMedia.configuration)
        return s
    }

    private func thread(_ count: Int, image numbers: Set<Int>) -> String {
        let long = String(repeating: "長い本文を折り返させて、見積もりと実際の高さをずらします。", count: 4)
        return dat(count) { numbers.contains($0) ? image : $0 == 1 ? "&gt;&gt;150" : $0 % 5 == 1 ? long : "本文\($0)" }
    }

    /// レス `number` の枠が本文に置かれて画面内にあり、画像を持つ
    private func expectShown(_ s: Screen, _ number: Int, _ tag: String) async throws {
        func walk(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(walk) }
        try await s.wait {
            walk(s.controller.text).compactMap { $0 as? MediaView }.contains {
                $0.key.post == number && $0.picture != nil
                    && $0.convert($0.bounds, to: s.controller.text).intersects(s.controller.scroll.contentView.bounds)
            }
        }
        let placed = walk(s.controller.text).compactMap { ($0 as? MediaView)?.key.post }
        #expect(placed.contains(number), "\(tag) y=\(s.y) \(placed)")
    }

    @Test(arguments: [(nil, 2), (14, 17), (300, 298)] as [(Int?, Int)])
    func 開いた直後に画面内の枠が出る(read: Int?, number: Int) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        await s.transport.set(datURL(viewA), thread(300, image: [number]))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 300)
        if let read { s.model.markRead(upTo: read) }
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 300)
        try await expectShown(s, number, "開いた直後")
    }

    @Test func 移った後と組み直した後と追記の後も枠が出る() async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.autoScroll = true
        s.controller.reducesMotion = { true }
        await s.transport.set(datURL(viewA), thread(300, image: [2, 101, 150, 301]))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 300)
        s.model.markRead(upTo: 100)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 300)
        try await expectShown(s, 101, "開いた直後")
        s.scroll(to: 0)
        try await expectShown(s, 2, "先頭へ送った後")
        s.click(">>150")
        try await expectShown(s, 150, ">>N で移った後")
        s.controller.jumpToFirstUnread()
        try await expectShown(s, 101, "ここから新着へ移った後")
        s.preferences.mediaDisplay = .all
        try await expectShown(s, 101, "設定を変えた後")
        s.preferences.showsTree = true
        try await s.wait { s.string.contains("\u{FFFC}") }
        s.controller.select(post: 150)
        try await expectShown(s, 150, "ツリーへ切り替えた後")
        s.preferences.showsTree = false
        s.controller.select(post: 101)
        try await expectShown(s, 101, "番号順へ戻した後")
        // 高さは見積もりなので、末尾へはアプリの操作で移る
        s.controller.text.scrollToEndOfDocument(nil)
        await s.transport.set(datURL(viewA), thread(301, image: [2, 101, 150, 301]))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 301 }
        try await expectShown(s, 301, "追記の後")
    }
}
