import AppKit
import ItamaeCore

/// `>>1` の先のレスを本文の上に浮かべる。読むだけで、選択もリンクもない
final class PostPopover: NSGlassEffectView {
    static let limit = 5
    private static let inset = NSSize(width: 14, height: 10)

    let label = NSTextField(wrappingLabelWithString: "")
    /// 長いレスを切っても見えるように、本文とは別に下へ置く
    let more = NSTextField(labelWithString: "")
    /// 全部を出すのに要る大きさ
    private(set) var fittingHeight: CGFloat = 0

    /// `posts` は実際にあるレスだけ
    init(posts: [Post], style: PostStyle, width: CGFloat) {
        super.init(frame: .zero)
        let text = NSMutableAttributedString(
            attributedString: PostRenderer.render(Array(posts.prefix(Self.limit)), style: style).text)
        let all = NSRange(location: 0, length: text.length)
        text.removeAttribute(.link, range: all)
        // 浮かせる小さな枠では、レスの間を本文より詰める
        text.enumerateAttribute(.paragraphStyle, in: all) { value, range, _ in
            guard let paragraph = (value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle else { return }
            paragraph.paragraphSpacingBefore = min(paragraph.paragraphSpacingBefore, 10)
            text.addAttribute(.paragraphStyle, value: paragraph, range: range)
        }
        text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
        label.attributedStringValue = text
        label.isSelectable = false
        more.stringValue = posts.count > Self.limit ? "ほか \(posts.count - Self.limit) 件" : ""
        more.font = .systemFont(ofSize: 12)
        more.textColor = .secondaryLabelColor

        let textWidth = width - Self.inset.width * 2
        let height = ceil(label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100_000)).height)
        label.frame = NSRect(x: Self.inset.width, y: Self.inset.height, width: textWidth, height: height)
        let footer = more.stringValue.isEmpty ? 0 : more.intrinsicContentSize.height + 6
        fittingHeight = height + footer + Self.inset.height * 2

        let body = FlippedView(frame: NSRect(x: 0, y: footer + Self.inset.height, width: width,
                                             height: fittingHeight - footer - Self.inset.height))
        body.clipsToBounds = true
        body.autoresizingMask = .height
        body.addSubview(label)
        more.frame = NSRect(x: Self.inset.width, y: Self.inset.height, width: textWidth,
                            height: more.intrinsicContentSize.height)
        more.isHidden = footer == 0
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: fittingHeight))
        content.addSubview(body)
        content.addSubview(more)
        contentView = content
        cornerRadius = 10
        frame.size = NSSize(width: width, height: fittingHeight)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    // 長いレスは下を切るので、上端をそろえる
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}
