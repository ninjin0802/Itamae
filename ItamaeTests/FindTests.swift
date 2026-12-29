import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 一致は 1（半角）、3（全角）、40（大文字まじり）の3件
private func findBody(_ number: Int) -> String {
    [1: "apple を食べた", 3: "ＡＰＰＬＥ の話 &gt;&gt;1", 40: "Apple と ｱｯﾌﾟﾙ"][number] ?? "本文\(number) <br> 2行目 <br> 3行目"
}

@MainActor struct FindTests {
    private func opened(_ count: Int = 40) async throws -> Screen {
        let s = Screen()
        await s.transport.set(datURL(viewA), dat(count, findBody))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: count)
        return s
    }

    private func search(_ s: Screen, _ query: String) -> String {
        s.controller.find.open()
        s.controller.find.field.stringValue = query
        s.controller.find.search()
        return s.controller.find.count.stringValue
    }

    private func isShown(_ s: Screen, _ number: Int) -> Bool {
        s.controller.cardRect(number)?.intersects(s.controller.scroll.contentView.bounds) == true
    }

    @Test func 全角半角と大小を区別せずに件数と位置を出し端で折り返す() async throws {
        let s = try await opened(); defer { s.clean() }
        #expect(s.controller.find.isHidden)
        #expect(search(s, "apple") == "1/3")
        #expect(!s.controller.find.isHidden && isShown(s, 1))
        s.controller.find.step(1)
        #expect(s.controller.find.count.stringValue == "2/3" && isShown(s, 3))
        s.controller.find.step(1)
        #expect(s.controller.find.count.stringValue == "3/3" && isShown(s, 40))
        s.controller.find.step(1)
        #expect(s.controller.find.count.stringValue == "1/3" && isShown(s, 1))
        s.controller.find.step(-1)
        #expect(s.controller.find.count.stringValue == "3/3" && isShown(s, 40))
        #expect(search(s, "アップル") == "1/1")
        #expect(search(s, "みかん") == "0件")
        #expect(search(s, "") == "")
    }

    @Test func 欄は上の境目から離れ開いても読む位置がずれない() async throws {
        let s = try await opened(); defer { s.clean() }
        s.controller.scroll.contentView.scroll(to: NSPoint(x: 0, y: 300))
        let y = s.y
        s.controller.find.open()
        s.controller.view.layoutSubtreeIfNeeded()
        let bar = s.controller.find.convert(s.controller.find.bounds, to: s.controller.view)
        let field = s.controller.find.field.convert(s.controller.find.field.bounds, to: s.controller.view)
        #expect(bar.maxY - field.maxY >= 8 && field.minY - bar.minY >= 6, "\(bar) \(field)")
        #expect(abs(s.y - y) < 1)
    }

    @Test func 探すのは本文と名前とIDだけ() async throws {
        let s = try await opened(); defer { s.clean() }
        #expect(search(s, "名無し").hasSuffix("/40"))
        #expect(search(s, "ID:x").hasSuffix("/40"))
        #expect(search(s, "2026/12/29") == "0件")
        #expect(search(s, "食べた") == "1/1")
        // 本文の中のアンカーも本文
        #expect(search(s, ">>1") == "1/1")
    }

    @Test func 別の一致へ移ると自動スクロールを切り増えたレスも探す() async throws {
        let s = try await opened(); defer { s.clean() }
        #expect(search(s, "apple") == "1/3")
        s.controller.follow()
        s.controller.find.step(1)
        #expect(!s.controller.isFollowing)
        let y = s.y
        await s.transport.set(datURL(viewA), dat(41) { $0 == 41 ? "apple" : findBody($0) })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 41 && s.controller.find.count.stringValue == "2/4" }
        // 更新では動かさない
        #expect(abs(s.y - y) < 1)
        // 組み直しても今の一致を保つ
        s.preferences.showsTree = true
        try await s.wait { s.controller.find.count.stringValue == "2/4" && s.controller.ranges[3]!.location > s.controller.ranges[1]!.location }
    }

    @Test func 今の一致のレスを完全に隠すと番号が後の一致へ移る() async throws {
        let s = try await opened(); defer { s.clean() }
        s.preferences.hidesNG = true
        #expect(search(s, "apple") == "1/3")
        s.controller.find.step(1)
        s.model.addNG(NGEntry(.word, "の話"))
        try await s.wait { s.controller.ranges.count == 39 && s.controller.find.count.stringValue.hasSuffix("/2") }
        #expect(s.controller.find.count.stringValue == "2/2")
    }

    @Test func エスケープで閉じ別のスレを開くと閉じる() async throws {
        let s = try await opened(); defer { s.clean() }
        _ = search(s, "apple")
        let editor = try #require(s.controller.find.field.currentEditor() as? NSTextView)
        #expect(s.controller.find.control(s.controller.find.field, textView: editor,
                                          doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        #expect(s.controller.find.isHidden && s.window.firstResponder === s.controller.text)
        _ = search(s, "apple")
        try await s.open(viewB, count: 2)
        #expect(s.controller.find.isHidden && s.controller.find.count.stringValue == "")
    }
}

extension ToolbarTests {
    @Test func 検索のキーはメニューにありスレを開くまで押せない() async throws {
        let m = Main(); defer { m.clean() }
        let menu = try #require(NSApp.mainMenu?.item(withTitle: "編集")?.submenu)
        let items = try ["スレ内を検索…", "次を検索", "前を検索"].map { try #require(menu.item(withTitle: $0)) }
        #expect(items.map(\.keyEquivalent) == ["f", "g", "G"])
        #expect(items.allSatisfy { !m.controller.validateMenuItem($0) })
        try await m.open(3)
        #expect(items.allSatisfy { m.controller.validateMenuItem($0) })
        NSApp.sendAction(try #require(items[0].action), to: m.controller, from: items[0])
        #expect(!m.posts.find.isHidden)
    }
}
