import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 2 と 3 は離れた返信（30→2、31→3）を持ち、ツリーでは大きな番号が上に来る
private func treeBody(_ number: Int) -> String {
    [30: "&gt;&gt;2 返信", 31: "&gt;&gt;3 返信", 32: "&gt;&gt;30 返信"][number] ?? "本文\(number) <br> 2行目 <br> 3行目"
}

@MainActor struct TreeViewTests {
    private func shown(_ s: Screen) -> [Int] {
        s.controller.ranges.sorted { $0.value.location < $1.value.location }.map(\.key)
    }

    private func tree(_ count: Int, _ body: (Int) -> String = treeBody) async throws -> Screen {
        let s = Screen()
        s.preferences.showsTree = true
        await s.transport.set(datURL(viewA), dat(count, body))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: count)
        return s
    }

    @Test func 設定は初期値が番号順で戻せる() {
        let s = Screen(); defer { s.clean() }
        #expect(!s.preferences.showsTree)
        s.preferences.showsTree = true
        #expect(Preferences(defaults: UserDefaults(suiteName: s.suite)!).showsTree)
        s.preferences.reset()
        #expect(!s.preferences.showsTree)
    }

    @Test func 返信を下に右へずらして並べ選択とコピーは見た目の順() async throws {
        let s = try await tree(40); defer { s.clean() }
        #expect(Array(shown(s).prefix(6)) == [1, 2, 30, 32, 3, 31])
        let second = try #require(s.controller.cardRect(2)), reply = try #require(s.controller.cardRect(30))
        let deep = try #require(s.controller.cardRect(32))
        #expect(reply.minX - second.minX == 20 && deep.minX - second.minX == 40)
        #expect(reply.maxX == second.maxX && reply.minY > second.maxY)
        #expect(s.controller.rects(NSRange(location: s.controller.ranges[30]!.location, length: 1))[0].minX
            - s.controller.rects(NSRange(location: s.controller.ranges[2]!.location, length: 1))[0].minX == 20)
        #expect(s.controller.divider == nil)

        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        s.controller.text.selectAll(nil)
        #expect(s.controller.text.writeSelection(to: pasteboard, types: s.controller.text.writablePasteboardTypes))
        let copied = try #require(pasteboard.string(forType: .string))
        #expect(copied.range(of: "\n30　")!.lowerBound < copied.range(of: "\n3　")!.lowerBound)

        let rotor = s.controller.text.accessibilityCustomRotors()[0]
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .next
        var numbers: [String] = []
        for _ in 0..<4 {
            let found = try #require(s.controller.rotor(rotor, resultFor: search))
            numbers.append(String((found.customLabel ?? "").prefix { $0.isNumber }))
            search.currentItem = found
        }
        #expect(numbers == ["1", "2", "30", "32"])
        search.searchDirection = .previous
        #expect(s.controller.rotor(rotor, resultFor: search)?.customLabel?.hasPrefix("30　") == true)
    }

    @Test func 切り替えても画面の先頭のレスを保つ() async throws {
        let s = try await tree(40); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        for showsTree in [false, true] {
            s.preferences.showsTree = showsTree
            try await s.wait { (self.shown(s) == Array(1...40)) != showsTree }
            #expect(abs(s.gap(20) - 5) < 1)
        }
        // 番号順へ戻せば、字下げも消える
        s.preferences.showsTree = false
        try await s.wait { self.shown(s) == Array(1...40) }
        #expect(s.controller.cardRect(30)!.minX == s.controller.cardRect(2)!.minX)
    }

    @Test func 既読は途切れず見えたところまでしか進めない() async throws {
        let s = try await tree(40); defer { s.clean() }
        s.controller.readWait = {}
        // 開いたときの予定は本物の待ちなので、予定し直す
        s.scroll(to: 1)
        s.scroll(to: 0)
        // 先頭の画面には 1 2 30 32 … が見える
        try await s.wait { s.readUpTo >= 2 }
        #expect(s.controller.lastVisiblePost()! >= 30)
        #expect(s.readUpTo <= 3)

        // 下まで少しずつ見れば、全部読んだことになる
        var y: CGFloat = 0
        while y < s.controller.text.frame.height {
            s.scroll(to: min(y, s.controller.text.frame.height - s.height))
            await s.controller.readTask?.value
            y += s.height * 0.8
        }
        try await s.wait { s.readUpTo == 40 }
    }

    @Test func 新着は見出しに付けて線は出さずNで順に移る() async throws {
        let s = try await tree(40); defer { s.clean() }
        #expect(!s.string.contains("新着"))
        s.model.markRead(upTo: 29)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 40)
        #expect(s.controller.divider == nil && !s.string.contains("ここから新着"))
        #expect(s.string.components(separatedBy: "　新着\n").count == 12)
        // 最初の新着は、番号ではなく表示で上にあるもの
        #expect(s.gap(30) > 0 && s.gap(30) < 30)
        s.controller.jumpToFirstUnread()
        #expect(s.gap(32) > 0 && s.gap(32) < 30)
        s.controller.jumpToFirstUnread()
        #expect(s.gap(31) > 0 && s.gap(31) < 30)
        s.scroll(to: .greatestFiniteMagnitude)
        s.scroll(to: s.controller.text.frame.height - s.height)
        s.controller.jumpToFirstUnread()
        #expect(s.gap(30) > 0 && s.gap(30) < 30)

        // 番号順に戻すと、線は同じ位置に出る
        s.preferences.showsTree = false
        try await s.wait { s.controller.divider == 30 }
        #expect(!s.string.contains("　新着\n"))
    }

    @Test func 全部読んだスレは末尾から見せる() async throws {
        let s = try await tree(40); defer { s.clean() }
        s.model.markRead(upTo: 40)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 40)
        #expect(abs(s.y - (s.controller.text.frame.height - s.height)) < 1 && s.y > 0)
    }

    @Test func 更新で途中に入っても画面の先頭のレスを動かさない() async throws {
        let s = try await tree(30); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        await s.transport.set(datURL(viewA), dat(40) { $0 > 30 ? "&gt;&gt;1 追加" : treeBody($0) })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 40 }
        #expect(shown(s).firstIndex(of: 31)! < shown(s).firstIndex(of: 20)!)
        #expect(abs(s.gap(20) - 5) < 1)
    }

    @Test func 狭い幅では本文を240より細くせず字下げを詰める() async throws {
        let chain: (Int) -> String = { $0 == 1 ? "本文" : "&gt;&gt;\($0 - 1) 返信の本文です。長さを持たせて折り返させます。" }
        let s = try await tree(30, chain); defer { s.clean() }
        func widest() throws -> CGFloat {
            try #require(s.controller.cardRect(12)).minX - s.controller.cardRect(1)!.minX
        }
        #expect(try widest() == 100)
        for width: CGFloat in [380, 330, 600] {
            s.window.setContentSize(NSSize(width: width, height: 500))
            s.controller.view.layoutSubtreeIfNeeded()
            let text = s.controller.text.textContainer!.size.width
            #expect(try widest() == min(100, text - 240))
            for number in 1...12 {
                let card = try #require(s.controller.cardRect(number)), range = s.controller.ranges[number]!
                for rect in s.controller.rects(NSRange(location: range.location, length: range.length - 1)) where rect.width > 0 {
                    #expect(card.insetBy(dx: -0.5, dy: -0.5).contains(rect), "\(width) \(number) \(card) \(rect)")
                }
            }
        }
        // 字下げした段落でも、画面の先頭と見えているレスを調べられる
        s.scroll(to: s.controller.top(of: 8)! - 5)
        #expect(s.controller.lastVisiblePost()! >= 8)
        s.preferences.showsTree = false
        try await s.wait { s.controller.cardRect(12)!.minX == s.controller.cardRect(1)!.minX }
        #expect(abs(s.gap(8) - 5) < 1, "\(s.gap(8)) \(s.y) \(s.controller.text.frame.height)")
    }
}

extension CardDrawTests {
    // 画面の上へ続くレスは見出しの配置が捨てられるので、実際に描画が回るウインドウで確かめる
    @Test(arguments: [false, true]) func 画面の上へ続くレスを読んでいて切り替えても位置を保つ(isStandard: Bool) async throws {
        // 等倍の画面では丸めの幅が 1 pt になる
        let s = shown(windowClass: isStandard ? StandardWindow.self : NSWindow.self)
        defer { s.window.orderOut(nil); s.clean() }
        let long = String(repeating: "長い本文を折り返させて、画面より高いレスにします。", count: 30)
        await s.transport.set(datURL(viewA), dat(1002) { n in
            n == 26 ? long : n > 30 && n % 5 == 0 ? "&gt;&gt;\(n * 13 % (n - 1) + 1) 返信" : "本文\(n)"
        })
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 1002)
        s.model.markRead(upTo: 26)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 1002)
        try await settle(s)
        func bottom() -> CGFloat {
            s.controller.cards.first { $0.number == 26 }.map { $0.rect.maxY - s.y } ?? .infinity
        }
        let opened = bottom()
        #expect(opened > 0 && opened < s.height / 2, "\(opened)")
        // 何度も往復して、ずれが積み重ならないことを見る
        for showsTree in Array(repeating: [true, false], count: 5).joined() {
            s.preferences.showsTree = showsTree
            try await s.wait { s.string.contains("ここから新着") != showsTree }
            try await settle(s)
            #expect(abs(bottom() - opened) < 1, "ツリー \(showsTree): \(bottom()) != \(opened)")
        }
    }
}

private final class StandardWindow: NSWindow {
    override var backingScaleFactor: CGFloat { 1 }
}
