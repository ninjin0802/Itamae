import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 作り物。2 は罫線の表、3 は幅に入らない長い線
private func artBody(_ number: Int) -> String {
    let table = "┌───┬───┐ <br> │　あ　│　い　│ <br> ├───┼───┤ <br> └───┴───┘"
    let wide = Array(repeating: "＼" + String(repeating: "＿", count: 60) + "／", count: 3).joined(separator: " <br> ")
    return number == 2 ? table : number == 3 ? wide : "本文\(number)"
}

@MainActor struct AsciiArtViewTests {
    private func opened() async throws -> Screen {
        let s = Screen()
        await s.transport.set(datURL(viewA), dat(20, artBody))
        await s.transport.set(datURL(viewB), dat(2, artBody))
        try await s.open(viewA, count: 20)
        return s
    }

    /// 本文の最初の文字の属性
    private func body(_ s: Screen, _ number: Int) -> [NSAttributedString.Key: Any] {
        let string = s.string as NSString
        let start = NSMaxRange(string.paragraphRange(for: NSRange(location: s.controller.ranges[number]!.location, length: 0)))
        return s.controller.text.textStorage!.attributes(at: start, effectiveRange: nil)
    }

    private func font(_ s: Screen, _ number: Int) -> NSFont { body(s, number)[.font] as! NSFont }

    /// 本文の行が、画面で何行になっているか
    private func lines(_ s: Screen, _ number: Int) -> (count: Int, right: CGFloat) {
        let string = s.string as NSString
        let post = s.controller.ranges[number]!
        let start = NSMaxRange(string.paragraphRange(for: NSRange(location: post.location, length: 0)))
        let rects = s.controller.rects(NSRange(location: start, length: NSMaxRange(post) - 1 - start))
        return (Set(rects.map { $0.minY.rounded() }).count, rects.map(\.maxX).max() ?? 0)
    }

    private func toggle(_ s: Screen, _ number: Int) throws -> NSMenuItem {
        let at = s.controller.ranges[number]!.location
        let item = try #require(s.controller.artMenu(at: at).first)
        #expect(item.title == "アスキーアートとして表示")
        return item
    }

    @Test func フォントはMSPゴシックと同じ字幅でライセンスを同梱する() throws {
        let font = try #require(AsciiArtFont.font(size: 16))
        #expect(font.fontName == "Monapo")
        func width(_ string: String) -> CGFloat { (string as NSString).size(withAttributes: [.font: font]).width }
        // MS Pゴシックの 16px は、半角空白 5、全角空白 11
        #expect(width(" ") == 5 && width("　") == 11 && width("─") == 16 && width("／") == 16)
        #expect(Bundle.main.url(forResource: "IPA_Font_License_Agreement_v1.0", withExtension: "txt") != nil)
        #expect(Bundle.main.url(forResource: "Monapo-README", withExtension: "txt") != nil)
    }

    @Test func 見分けたレスだけフォントを変え行間を詰めて折り返さない() async throws {
        let s = try await opened(); defer { s.clean() }
        s.preferences.lineSpacing = .wide
        try await s.wait { (self.body(s, 1)[.paragraphStyle] as! NSParagraphStyle).lineSpacing > 10 }
        #expect(font(s, 1).fontName != "Monapo")
        #expect(font(s, 2).fontName == "Monapo" && font(s, 2).pointSize == 15)
        #expect((body(s, 2)[.paragraphStyle] as! NSParagraphStyle).lineSpacing == 0)
        #expect(lines(s, 2).count == 4)
        // 幅に入らなければ縮める
        #expect(font(s, 3).pointSize < 10, "\(font(s, 3).pointSize)")
        let card = try #require(s.controller.cardRect(3))
        #expect(lines(s, 3).count == 3 && lines(s, 3).right <= card.maxX)
    }

    @Test func 見出しと1行目の間はふつうの本文と同じくらい空け行どうしは詰める() async throws {
        let s = try await opened(); defer { s.clean() }
        /// 見出しの行の中心から本文の行の中心まで
        func centers(_ number: Int) -> [CGFloat] {
            let rects = s.controller.rects(s.controller.ranges[number]!)
            return Array(Set(rects.map(\.midY))).sorted()
        }
        let plain = centers(1), art = centers(2)
        #expect(abs((art[1] - art[0]) - (plain[1] - plain[0])) <= 2, "\(plain) \(art)")
        #expect(art[2] - art[1] <= 17, "\(art)")
    }

    @Test func 幅を変えると縮め直す() async throws {
        let s = try await opened(); defer { s.clean() }
        let narrow = font(s, 3).pointSize
        s.window.setContentSize(NSSize(width: 900, height: 500))
        s.controller.view.layoutSubtreeIfNeeded()
        try await s.wait { self.font(s, 3).pointSize > narrow }
        #expect(lines(s, 3).count == 3)
    }

    @Test func 右クリックで切り替え開いている間だけ覚える() async throws {
        let s = try await opened(); defer { s.clean() }
        var item = try toggle(s, 2)
        #expect(item.state == .on)
        NSApp.sendAction(item.action!, to: item.target, from: item)
        #expect(font(s, 2).fontName != "Monapo")
        item = try toggle(s, 1)
        #expect(item.state == .off)
        NSApp.sendAction(item.action!, to: item.target, from: item)
        #expect(font(s, 1).fontName == "Monapo")
        // 更新で増えても残る
        await s.transport.set(datURL(viewA), dat(21, artBody))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 21 }
        #expect(font(s, 1).fontName == "Monapo" && font(s, 2).fontName != "Monapo")
        try await s.open(viewB, count: 2)
        #expect(font(s, 1).fontName != "Monapo" && font(s, 2).fontName == "Monapo")
    }

    @Test func ポップアップでも同じフォント() throws {
        let posts = [Post(number: 2, name: "名無し", mail: "", date: "", id: nil, rawBody: artBody(2))]
        let style = PostStyle(fontName: nil, fontSize: 15, lineSpacing: .standard)
        let popover = PostPopover(posts: posts, style: style, mine: [], width: 420)
        let text = popover.label.attributedStringValue
        let at = (text.string as NSString).range(of: "┌").location
        #expect((text.attribute(.font, at: at, effectiveRange: nil) as? NSFont)?.fontName == "Monapo")
    }

    @Test func クレジットにフォントとライセンスを出す() throws {
        let credits = CreditsWindowController()
        var opened: [URL] = []
        credits.openURL = { opened.append($0) }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        let views = all(credits.window!.contentView!)
        #expect(views.contains { ($0 as? NSTextField)?.stringValue.contains("Monapo") == true })
        credits.fontLicense.performClick(nil)
        #expect(opened.first?.lastPathComponent == "IPA_Font_License_Agreement_v1.0.txt")
    }
}
