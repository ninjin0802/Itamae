import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private func post(_ number: Int, _ body: String) -> Post {
    Post(number: number, name: "名無しさん", mail: "", date: "2026/12/29(火) 20:14:02.12", id: "xxxx", rawBody: body)
}

private let style = PostStyle(fontName: nil, fontSize: 15, lineSpacing: .standard)

@MainActor struct PostRendererTests {
    @Test func 見出し行は小さく薄く本文は設定の字体と行間() throws {
        let rendered = PostRenderer.render([post(1, "本文 <br> 2行目")], style: PostStyle(fontName: "Menlo-Regular", fontSize: 20,
                                                                                    lineSpacing: .wide))
        #expect(rendered.text.string == "1　名無しさん　2026/12/29(火) 20:14:02.12　ID:xxxx\n本文 \n 2行目\n")
        let head = rendered.text.attributes(at: 2, effectiveRange: nil)
        #expect((head[.font] as? NSFont)?.pointSize == 16)
        #expect(head[.foregroundColor] as? NSColor == .secondaryLabelColor)
        let at = (rendered.text.string as NSString).range(of: "本文").location
        let body = rendered.text.attributes(at: at, effectiveRange: nil)
        #expect((body[.font] as? NSFont)?.fontName == "Menlo-Regular")
        #expect((body[.font] as? NSFont)?.pointSize == 20)
        #expect(body[.foregroundColor] as? NSColor == .labelColor)
        let narrow = PostRenderer.render([post(1, "本文")], style: PostStyle(fontName: nil, fontSize: 20, lineSpacing: .narrow))
        let spacing = { (text: NSAttributedString, at: Int) in
            (text.attribute(.paragraphStyle, at: at, effectiveRange: nil) as? NSParagraphStyle)?.lineSpacing ?? 0
        }
        #expect(spacing(rendered.text, at) > spacing(narrow.text, narrow.text.length - 2))
    }

    @Test func アンカーとリンクとスレに専用の属性が付きrangesが各レスを指す() {
        let rendered = PostRenderer.render([
            post(1, "&gt;&gt;1-3 https://example.com/a"),
            post(2, "ttps://egg.5ch.io/test/read.cgi/software/1768580567/"),
        ], style: style)
        let text = rendered.text.string as NSString
        func value(_ key: NSAttributedString.Key, _ found: String) -> Any? {
            rendered.text.attribute(key, at: text.range(of: found).location, effectiveRange: nil)
        }
        #expect(value(.postAnchor, ">>1-3") as? ClosedRange<Int> == 1...3)
        #expect(value(.postLink, "https://example.com/a") as? URL == URL(string: "https://example.com/a"))
        #expect((value(.postThread, "ttps://egg") as? ThreadLink)?.host == "egg.5ch.io")
        for found in [">>1-3", "https://example.com/a", "ttps://egg"] {
            #expect(value(.link, found) != nil)
        }
        #expect(value(.postAnchor, "名無し") == nil && value(.link, "名無し") == nil)

        let first = text.substring(with: rendered.ranges[1]!), second = text.substring(with: rendered.ranges[2]!)
        #expect(first.hasPrefix("1　") && first.hasSuffix("https://example.com/a\n"))
        #expect(second.hasPrefix("2　") && second.hasSuffix("1768580567/\n"))
        #expect(first + second == rendered.text.string)
        #expect(rendered.text.attribute(.postNumber, at: rendered.ranges[2]!.location, effectiveRange: nil) as? Int == 2)
    }
}
