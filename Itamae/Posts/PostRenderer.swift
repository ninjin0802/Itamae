import AppKit
import ItamaeCore

extension NSAttributedString.Key {
    /// レスの見出し行の番号
    static let postNumber = NSAttributedString.Key("itamaePostNumber")
    static let postDivider = NSAttributedString.Key("itamaeDivider")
    static let postAnchor = NSAttributedString.Key("itamaeAnchor")
    static let postLink = NSAttributedString.Key("itamaeLink")
    static let postThread = NSAttributedString.Key("itamaeThread")
    /// NG で畳んだレスの `表示`
    static let postReveal = NSAttributedString.Key("itamaeReveal")
    /// 返信の見出しの上に添える、元のレスの行
    static let postSource = NSAttributedString.Key("itamaeSource")
}

extension NSColor {
    /// カード表示の地とカード。意味の名前に合う組がないので、ここだけで定義する
    static let postPage = dynamic(light: 0.945, dark: 0.11)
    static let postCard = dynamic(light: 1, dark: 0.17)
    /// レスの上に重ねるガラスの色。低い欄の素のガラスは後ろをぼかさず、文字が重なって読めない
    static let postGlass = dynamic(light: 1, dark: 0.17, alpha: 0.93)

    private static func dynamic(light: CGFloat, dark: CGFloat, alpha: CGFloat = 1) -> NSColor {
        NSColor(name: nil) { NSColor(white: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light, alpha: alpha) }
    }
}

struct PostStyle: Equatable, Sendable {
    let fontName: String?
    let fontSize: Double
    let lineSpacing: Preferences.LineSpacing
    var accent: String? = nil
    var accentColor: NSColor { .accent(accent) }
}

struct RenderedThread {
    let text: NSAttributedString
    let ranges: [Int: NSRange]
    /// 幅で縮める大きさが変わるので、組み直すかの判断に使う
    var hasArt = false
}

enum PostRenderer {
    /// ツリーの字下げ。本文の幅 `width` を 240 pt より細くしない
    static func indent(depth: Int, width: CGFloat) -> CGFloat {
        min(CGFloat(min(depth, 5)) * 20, max(0, width - 240))
    }

    /// `posts` は表示する順
    @MainActor static func render(_ posts: [Post], style: PostStyle, indents: [Int: CGFloat] = [:], newFrom: Int? = nil,
                       mine: Set<Int> = [], media: MediaContext? = nil,
                       ng: [Int: NGEntry.Kind] = [:], hidesNG: Bool = false, canReveal: Bool = true,
                       width: CGFloat = 0, art: [Int: Bool] = [:], sources: [Int: String] = [:],
                       body parse: (Post) -> [PostSegment] = { PostBody.parse($0.rawBody) }) -> RenderedThread {
        let size = style.fontSize
        let font = style.fontName.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
        let small = NSFont.systemFont(ofSize: (size * 0.8).rounded())

        let headParagraph = NSMutableParagraphStyle()
        // カードの内側の余白（上下 12）とカードの間（10）を、ここで空ける
        headParagraph.paragraphSpacingBefore = 34
        headParagraph.paragraphSpacing = 2
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = size * [.narrow: 0.2, .standard: 0.45, .wide: 0.75][style.lineSpacing, default: 0.45]

        let head: [NSAttributedString.Key: Any] = [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: headParagraph,
        ]
        let plain: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: bodyParagraph,
        ]

        let text = NSMutableAttributedString()
        var ranges: [Int: NSRange] = [:]
        var hasArt = false
        func append(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        func link(_ label: String, _ key: NSAttributedString.Key, _ value: Any, target: Any,
                  in plain: [NSAttributedString.Key: Any]) {
            var attributes = plain
            attributes[key] = value
            // 標準の属性も付けると、指の形のカーソル、クリック、VoiceOver のリンクが使える
            attributes[.link] = target
            attributes[.foregroundColor] = style.accentColor
            append(label, attributes)
        }
        func indented(_ attributes: [NSAttributedString.Key: Any], _ indent: CGFloat) -> [NSAttributedString.Key: Any] {
            guard indent > 0, let paragraph = (attributes[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy()
                    as? NSMutableParagraphStyle
            else { return attributes }
            paragraph.firstLineHeadIndent = indent
            paragraph.headIndent = indent
            var attributes = attributes
            attributes[.paragraphStyle] = paragraph
            return attributes
        }
        /// 本文の下に、画像と動画の枠を横に並べる。入らなければ折り返す
        func appendMedia(_ segments: [PostSegment], of number: Int, _ plain: [NSAttributedString.Key: Any]) {
            guard let media else { return }
            var links: [MediaLink] = []
            for case .link(let url, _) in segments {
                if let link = MediaLink(url), !links.contains(link) { links.append(link) }
            }
            guard !links.isEmpty, let paragraph = (plain[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy()
                    as? NSMutableParagraphStyle
            else { return }
            paragraph.paragraphSpacingBefore = 8
            paragraph.lineSpacing = 8
            var attributes = plain
            attributes[.paragraphStyle] = paragraph
            attributes[.postMedia] = true
            for (index, link) in links.enumerated() {
                if index > 0 { append(" ", attributes) }
                var attachment = attributes
                attachment[.attachment] = MediaAttachment(post: number, link: link, context: media)
                append("\u{FFFC}", attachment)
            }
            append("\n", attributes)
        }
        for post in posts {
            let reason = ng[post.number]
            // 完全に隠すレスは、番号を詰めずに飛ばす
            if reason != nil, hidesNG { continue }
            let start = text.length
            let indent = indents[post.number] ?? 0
            var head = indented(head, indent)
            let plain = indented(plain, indent)
            if reason == nil, let source = sources[post.number],
               let paragraph = (head[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                paragraph.lineBreakMode = .byTruncatingTail
                var line = head
                line[.paragraphStyle] = paragraph.copy()
                line[.postSource] = true
                append("\(source)\n", line)
                // カードの上の余白は、添えた行が持つ
                paragraph.paragraphSpacingBefore = 0
                paragraph.lineBreakMode = .byWordWrapping
                head[.paragraphStyle] = paragraph
            }
            var number = head
            number[.postNumber] = post.number
            number[.font] = NSFont.systemFont(ofSize: (size * 0.87).rounded(), weight: .bold)
            number[.foregroundColor] = NSColor.labelColor
            append("\(post.number)", number)
            if let reason {
                append("　NG（\(reason.title)）", head)
                if canReveal {
                    append("　", head)
                    link("表示", .postReveal, post.number, target: "表示", in: head)
                }
                append("\n", head)
                ranges[post.number] = NSRange(location: start, length: text.length - start)
                continue
            }
            var tag = head
            tag[.font] = NSFont.systemFont(ofSize: small.pointSize, weight: .semibold)
            tag[.foregroundColor] = style.accentColor
            if mine.contains(post.number) { append("　自分", tag) }
            var searched = head
            searched[.postSearch] = true
            append("　", head)
            append(post.name, searched)
            append("　\(post.date)", head)
            if let id = post.id {
                append("　", head)
                append("ID:\(id)", searched)
            }
            if let newFrom, post.number >= newFrom { append("　新着", tag) }
            append("\n", head)
            let segments = parse(post)
            var body = plain
            let plainBody = string(of: segments)
            if art[post.number] ?? AsciiArt.isArt(plainBody) {
                hasArt = true
                body = artAttributes(body, plainBody, size: size, width: width - indent)
            }
            body[.postSearch] = true
            let bodyStart = text.length
            for segment in segments {
                switch segment {
                case .text(let string): append(string, body)
                case .anchor(let range, let label): link(label, .postAnchor, range, target: label, in: body)
                case .link(let url, let label): link(label, .postLink, url, target: url, in: body)
                case .thread(let thread, let label): link(label, .postThread, thread, target: label, in: body)
                }
            }
            append("\n", plain)
            // AA は行間がないので、1行目だけ見出しから離す
            if body[.font] as? NSFont != plain[.font] as? NSFont,
               let paragraph = (body[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
                paragraph.paragraphSpacingBefore = size * 0.6
                let first = (text.string as NSString).paragraphRange(for: NSRange(location: bodyStart, length: 0))
                text.addAttribute(.paragraphStyle, value: paragraph, range: first)
            }
            appendMedia(segments, of: post.number, plain)
            ranges[post.number] = NSRange(location: start, length: text.length - start)
        }
        return RenderedThread(text: text, ranges: ranges, hasArt: hasArt)
    }

    static func isArt(_ post: Post) -> Bool { AsciiArt.isArt(PostBody.plainText(post.rawBody)) }

    private static func string(of segments: [PostSegment]) -> String {
        segments.map {
            switch $0 {
            case .text(let text): text
            case .anchor(_, let label), .link(_, let label), .thread(_, let label): label
            }
        }.joined()
    }

    /// 折り返さず、行間を詰め、`width` に入らなければ縮める。`width` が 0 以下なら縮めない
    private static func artAttributes(_ plain: [NSAttributedString.Key: Any], _ string: String,
                                      size: CGFloat, width: CGFloat) -> [NSAttributedString.Key: Any] {
        guard var font = AsciiArtFont.font(size: size),
              let paragraph = (plain[.paragraphStyle] as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle
        else { return plain }
        let longest = string.split(separator: "\n").map { (String($0) as NSString).size(withAttributes: [.font: font]).width }
            .max() ?? 0
        // ちょうどの幅は端数で切れるので、1 pt 残す
        if width > 1, longest > width - 1 {
            font = AsciiArtFont.font(size: (size * (width - 1) / longest * 10).rounded(.down) / 10) ?? font
        }
        paragraph.lineSpacing = 0
        paragraph.lineBreakMode = .byClipping
        var attributes = plain
        attributes[.font] = font
        attributes[.paragraphStyle] = paragraph
        attributes[.ligature] = 0
        return attributes
    }

    /// 新着の境目の行。左右の線はレイアウト側で描く
    static func divider(style: PostStyle, label: String = "ここから新着") -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacingBefore = 34
        return NSAttributedString(string: "\(label)\n", attributes: [
            .font: NSFont.systemFont(ofSize: (style.fontSize * 0.75).rounded(), weight: .semibold),
            .foregroundColor: style.accentColor, .paragraphStyle: paragraph, .postDivider: true,
        ])
    }
}
