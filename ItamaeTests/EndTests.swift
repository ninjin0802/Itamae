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

    @Test(arguments: [false, true], [false, true])
    func 末尾にいて追記が続いても毎回最後のレスが見える(reducesMotion: Bool, tree: Bool) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        s.preferences.showsTree = tree
        s.controller.reducesMotion = { reducesMotion }
        await s.transport.set(datURL(viewA), thread(200))
        try await s.open(viewA, count: 200)
        s.controller.follow()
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
        var before = ""
        func expect(_ number: Int, _ gap: CGFloat, _ tag: String) async throws {
            try await settle(s)
            func state() -> String {
                "place=\(place(number)) y=\(s.y) h=\(s.controller.text.frame.height) w=\(s.controller.scroll.contentView.bounds.width) 倍率=\(s.window.backingScaleFactor)"
            }
            let first = state()
            let ok = abs(place(number) - gap) < 1
            if !ok { try await Task.sleep(for: .seconds(1)); s.window.displayIfNeeded() }
            #expect(ok, "\(tag) 期待 \(gap) / \(first) / 1秒後 \(state()) / 前 \(before)")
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
        before = "place=\(place(150)) y=\(s.y) h=\(s.controller.text.frame.height)"
        s.window.setContentSize(NSSize(width: 460, height: 700))
        s.controller.view.layoutSubtreeIfNeeded()
        try await expect(150, 18, "幅の変更")
        let found = rows(s)
        #expect(found.stray == 0 && found.text > 0)
    }
}

extension CardDrawTests {
    // 末尾から開くと、上の高さは見積もりのまま。長いレスが前と後ろのどちらに偏っていても末尾に着く
    @Test(arguments: [0, 1, 2]) func 途中から追いかけても末尾に着く(shape: Int) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        let long = String(repeating: "長い本文を折り返させて、見積もりと実際の高さをずらします。", count: 12)
        func thread(_ count: Int) -> String {
            shape == 0 ? self.thread(count) : dat(count) { ($0 < 700) == (shape == 1) ? long : "本文\($0)" }
        }
        await s.transport.set(datURL(viewA), thread(1000))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 1000)
        s.model.markRead(upTo: 1000)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 1000)
        try await settle(s)
        s.controller.reducesMotion = { false }
        func gap() -> CGFloat {
            s.controller.cards.last.map { $0.number == s.controller.ranges.count ? $0.rect.maxY + 22 - s.y - s.height : .infinity } ?? .infinity
        }
        for round in 0..<3 {
            for _ in 0...round * 4 { wheel(s, 600); try await settle(s) }
            s.controller.follow()
            try await settle(s)
            #expect(abs(gap()) < 2 && s.controller.isFollowing, "\(round): \(gap()) \(s.controller.cards.last?.number ?? 0)")
        }
        for count in [1001, 1040] {
            await s.transport.set(datURL(viewA), thread(count))
            s.now += 11
            await s.model.refresh()
            try await s.wait { s.controller.ranges.count == count }
            // 混んでいるとアニメーションが遅れるので、着くまで待ち、着いた後もそこに留まるかを見る
            try await s.wait { abs(gap()) < 2 }
            try await settle(s)
            #expect(abs(gap()) < 2 && s.controller.isFollowing, "\(count): \(gap())")
        }
    }

    @Test(arguments: [false, true], [0, 1, 2]) func 途中を読んでいて書き込み欄を開閉しても位置が変わらない(tree: Bool, shape: Int) async throws {
        let s = shown(); defer { s.window.orderOut(nil); s.clean() }
        let long = String(repeating: "長い本文を折り返させて、見積もりと実際の高さをずらします。", count: 12)
        s.preferences.showsTree = tree
        await s.transport.set(datURL(viewA), shape == 0 ? thread(1000) : dat(1000) { ($0 < 700) == (shape == 1) ? long : "本文\($0)" })
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 1000)
        s.model.markRead(upTo: 1000)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 1000)
        try await settle(s)
        func top() throws -> (Int, CGFloat) {
            let card = try #require(s.controller.cards.first { $0.rect.minY >= s.y })
            return (card.number, card.rect.minY - s.y)
        }
        s.controller.openCompose()
        s.controller.composer.body.insertText("1\n2\n3\n4\n5", replacementRange: NSRange(location: 0, length: 0))
        s.controller.closeCompose()
        for _ in 0..<4 {
            for _ in 0..<2 { wheel(s, 600); try await settle(s) }
            for open in [true, false] {
                let before = try top()
                // 読み上げなどが本文の全体を調べると、画面はそのままで高さの見積もりだけが変わる
                let layout = s.controller.text.textLayoutManager!
                layout.ensureLayout(for: layout.documentRange)
                if open { s.controller.openCompose() } else { s.controller.closeCompose() }
                try await settle(s)
                let after = try top()
                #expect(before.0 == after.0 && abs(before.1 - after.1) < 1.5, "\(open): \(before) → \(after)")
            }
        }
    }
}
