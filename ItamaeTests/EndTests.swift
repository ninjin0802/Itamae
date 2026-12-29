import AppKit
import ItamaeCore
import Testing
@testable import Itamae

extension CardDrawTests {
    /// 最後のカードの下の空き。全文が見えていれば、本文の余白（22 pt）になる
    private func blank(_ s: Screen, _ count: Int) -> CGFloat? {
        s.controller.cards.last.flatMap { $0.number == count ? s.y + s.height - $0.rect.maxY : nil }
    }

    private func expectEnd(_ s: Screen, _ count: Int, _ tag: String) async throws {
        try await settle(s)
        let found = blank(s, count)
        #expect(found.map { abs($0 - 22) <= 1 } == true, "\(tag) 空き \(found.map { "\($0)" } ?? "最後のレスがない") y=\(s.y) h=\(s.controller.text.frame.height)")
    }

    func settle(_ s: Screen) async throws {
        try await Task.sleep(for: .milliseconds(40))
        s.window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(10))
    }

    private func toEnd(_ s: Screen) async throws {
        s.controller.text.moveToEndOfDocument(nil)
        try await settle(s)
        s.controller.text.scrollToEndOfDocument(nil)
    }

    @Test(arguments: [false, true]) func 末尾へ移っても末尾の下に空白が残らない(tree: Bool) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), thread(300))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 300)
        s.model.markRead(upTo: 40)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 300)
        // ツリーでは返信が下へ集まるので、最後に表示されるレスを調べる
        let last = try #require(s.controller.ranges.max { $0.value.location < $1.value.location }?.key)
        try await settle(s)
        for _ in 0..<50 { wheel(s, -101) }
        try await toEnd(s)
        try await expectEnd(s, last, "送ってから末尾へ")

        s.model.markRead(upTo: 300)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 300)
        try await expectEnd(s, last, "全部読んだスレ")

        s.scroll(to: 0)
        try await settle(s)
        #expect(s.gap(1) > 0 && s.gap(1) < 40, "先頭 \(s.gap(1))")
        try await toEnd(s)
        try await expectEnd(s, last, "先頭から末尾へ")

        s.scroll(to: 0)
        try await settle(s)
        #expect(blank(s, last) == nil)
        // 下端まで送る。見積もりが外れても、高さが伸びて先へ進める
        for _ in 0..<600 where blank(s, last).map({ abs($0 - 22) <= 1 }) != true {
            wheel(s, -101)
            try await Task.sleep(for: .milliseconds(2))
        }
        try await expectEnd(s, last, "ホイールだけ")
    }

    @Test(arguments: [false, true]) func 末尾にいて追記が続いても毎回最後のレスが見える(reducesMotion: Bool) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.autoScroll = true
        s.controller.reducesMotion = { reducesMotion }
        await s.transport.set(datURL(viewA), thread(200))
        try await s.open(viewA, count: 200)
        try await toEnd(s)
        for count in stride(from: 203, through: 230, by: 3) {
            try await expectEnd(s, count - 3, "追記の前 \(count)")
            await s.transport.set(datURL(viewA), thread(count))
            s.now += 11
            await s.model.refresh()
            try await s.wait { s.controller.ranges.count == count }
            if !reducesMotion { try await s.wait { blank(s, count).map { abs($0 - 22) <= 1 } == true } }
            try await expectEnd(s, count, "追記 \(count)")
        }
    }

    @Test func 途中の追記と幅の変更と移動で位置がずれない() async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.autoScroll = true
        let body: (Int) -> String = { self.thread($0, first: "&gt;&gt;150") }
        await s.transport.set(datURL(viewA), body(200))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 200)
        s.model.markRead(upTo: 100)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 200)
        func place(_ number: Int) -> CGFloat {
            s.controller.cards.first { $0.number == number }.map { $0.rect.minY + 12 - s.y } ?? .infinity
        }
        func expect(_ number: Int, _ gap: CGFloat, _ tag: String) async throws {
            try await settle(s)
            #expect(abs(place(number) - gap) < 1, "\(tag) \(place(number)) != \(gap)")
        }
        try await settle(s)
        let opened = place(101)
        #expect(opened > 0 && opened < s.height / 2)
        s.scroll(to: 0)
        try await settle(s)
        s.controller.jumpToFirstUnread()
        try await expect(101, opened, "新着")
        s.controller.select(post: 150)
        try await expect(150, 18, "選択")
        s.scroll(to: 0)
        try await settle(s)
        s.click(">>150")
        try await expect(150, 18, ">>N")

        await s.transport.set(datURL(viewA), body(210))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 210 }
        try await expect(150, 18, "途中の追記")
        s.window.setContentSize(NSSize(width: 460, height: 700))
        s.controller.view.layoutSubtreeIfNeeded()
        try await expect(150, 18, "幅の変更")
        let found = rows(s)
        #expect(found.stray == 0 && found.text > 0)
    }
}
