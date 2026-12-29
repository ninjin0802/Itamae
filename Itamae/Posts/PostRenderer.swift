import AppKit
import ItamaeCore

extension NSAttributedString.Key {
    /// レスの見出し行の番号
    static let postNumber = NSAttributedString.Key("itamaePostNumber")
    static let postDivider = NSAttributedString.Key("itamaeDivider")
    static let postAnchor = NSAttributedString.Key("itamaeAnchor")
    static let postLink = NSAttributedString.Key("itamaeLink")
    static let postThread = NSAttributedString.Key("itamaeThread")
}

struct PostStyle: Equatable, Sendable {
    let fontName: String?
    let fontSize: Double
    let lineSpacing: Preferences.LineSpacing
}

struct RenderedThread {
    let text: NSAttributedString
    let ranges: [Int: NSRange]
}

enum PostRenderer {
    static func render(_ posts: [Post], style: PostStyle) -> RenderedThread {
        let size = style.fontSize
        let body = style.fontName.flatMap { NSFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
        let small = NSFont.systemFont(ofSize: (size * 0.8).rounded())

        let headParagraph = NSMutableParagraphStyle()
        headParagraph.paragraphSpacingBefore = 26
        headParagraph.paragraphSpacing = 3
        let bodyParagraph = NSMutableParagraphStyle()
        bodyParagraph.lineSpacing = size * [.narrow: 0.2, .standard: 0.45, .wide: 0.75][style.lineSpacing, default: 0.45]

        let head: [NSAttributedString.Key: Any] = [
            .font: small, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: headParagraph,
        ]
        let plain: [NSAttributedString.Key: Any] = [
            .font: body, .foregroundColor: NSColor.labelColor, .paragraphStyle: bodyParagraph,
        ]

        let text = NSMutableAttributedString()
        var ranges: [Int: NSRange] = [:]
        func append(_ string: String, _ attributes: [NSAttributedString.Key: Any]) {
            text.append(NSAttributedString(string: string, attributes: attributes))
        }
        func link(_ label: String, _ key: NSAttributedString.Key, _ value: Any, target: Any) {
            var attributes = plain
            attributes[key] = value
            // 標準の属性も付けると、指の形のカーソル、クリック、VoiceOver のリンクが使える
            attributes[.link] = target
            attributes[.foregroundColor] = NSColor.controlAccentColor
            append(label, attributes)
        }
        for post in posts {
            let start = text.length
            var number = head
            number[.postNumber] = post.number
            number[.font] = NSFont.systemFont(ofSize: small.pointSize, weight: .bold)
            append("\(post.number)", number)
            append((["", post.name, post.date] + (post.id.map { ["ID:\($0)"] } ?? [])).joined(separator: "　") + "\n", head)
            for segment in PostBody.parse(post.rawBody) {
                switch segment {
                case .text(let string): append(string, plain)
                case .anchor(let range, let label): link(label, .postAnchor, range, target: label)
                case .link(let url, let label): link(label, .postLink, url, target: url)
                case .thread(let thread, let label): link(label, .postThread, thread, target: label)
                }
            }
            append("\n", plain)
            ranges[post.number] = NSRange(location: start, length: text.length - start)
        }
        return RenderedThread(text: text, ranges: ranges)
    }

    /// 新着の境目の行。左右の線はレイアウト側で描く
    static func divider(style: PostStyle) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.paragraphSpacingBefore = 22
        return NSAttributedString(string: "ここから新着\n", attributes: [
            .font: NSFont.systemFont(ofSize: (style.fontSize * 0.75).rounded(), weight: .semibold),
            .foregroundColor: NSColor.controlAccentColor, .paragraphStyle: paragraph, .postDivider: true,
        ])
    }
}
