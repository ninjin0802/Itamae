import AppKit
import ItamaeCore

/// `>>1` の先のレスを本文の上に浮かべる。読むだけで、選択もリンクもない
final class PostPopover: NSGlassEffectView {
    static let limit = 5
    private static let inset = NSSize(width: 14, height: 10)

    let label = NSTextField(wrappingLabelWithString: "")
    /// 長いレスを切っても見えるように、本文とは別に下へ置く
    let more = NSTextField(labelWithString: "")
    /// 自分のレスの左に引く帯
    private(set) var bars: [NSBox] = []
    /// 全部を出すのに要る大きさ
    private(set) var fittingHeight: CGFloat = 0

    /// `posts` は実際にあるレスだけ
    init(posts: [Post], style: PostStyle, mine: Set<Int>, ng: [Int: NGEntry.Kind] = [:], width: CGFloat,
         art: [Int: Bool] = [:]) {
        super.init(frame: .zero)
        // NSTextField は左右に 2 pt ずつ余白を取る
        let rendered = PostRenderer.render(Array(posts.prefix(Self.limit)), style: style, mine: mine,
                                           ng: ng, canReveal: false,
                                           width: width - Self.inset.width * 2 - 4, art: art)
        let text = NSMutableAttributedString(attributedString: rendered.text)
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
        func measure() -> CGFloat {
            ceil(label.cell!.cellSize(forBounds: NSRect(x: 0, y: 0, width: textWidth, height: 100_000)).height)
        }
        // 帯の位置は、レスの手前までと終わりまでの高さを測って決める
        let spans = rendered.ranges.filter { mine.contains($0.key) }.map(\.value).map { range in
            label.attributedStringValue = text.attributedSubstring(from: NSRange(location: 0, length: max(0, range.location - 1)))
            let top = range.location == 0 ? 0 : measure() + 8
            label.attributedStringValue = text.attributedSubstring(from: NSRange(location: 0, length: NSMaxRange(range) - 1))
            return (top: top, bottom: measure())
        }
        label.attributedStringValue = text
        let height = measure()
        label.frame = NSRect(x: Self.inset.width, y: Self.inset.height, width: textWidth, height: height)
        let footer = more.stringValue.isEmpty ? 0 : more.intrinsicContentSize.height + 6
        fittingHeight = height + footer + Self.inset.height * 2

        let body = FlippedView(frame: NSRect(x: 0, y: footer + Self.inset.height, width: width,
                                             height: fittingHeight - footer - Self.inset.height))
        body.clipsToBounds = true
        body.autoresizingMask = .height
        body.addSubview(label)
        bars = spans.map { span in
            let bar = NSBox(frame: NSRect(x: 4, y: label.frame.minY + span.top, width: 3, height: span.bottom - span.top))
            bar.boxType = .custom
            bar.borderWidth = 0
            bar.fillColor = style.accentColor
            body.addSubview(bar)
            return bar
        }
        more.frame = NSRect(x: Self.inset.width, y: Self.inset.height, width: textWidth,
                            height: more.intrinsicContentSize.height)
        more.isHidden = footer == 0
        let content = NSView(frame: NSRect(x: 0, y: 0, width: width, height: fittingHeight))
        content.addSubview(body)
        content.addSubview(more)
        contentView = content
        backContent(content, radius: 10)
        cornerRadius = 10
        frame.size = NSSize(width: width, height: fittingHeight)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    // 長いレスは下を切るので、上端をそろえる
    private final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }
}

extension NSGlassEffectView {
    /// 中身の下に地の色を敷く。`tintColor` は、アプリが後ろにあるとき灰色に沈む
    func backContent(_ content: NSView, radius: CGFloat) {
        let back = NSBox(frame: content.bounds)
        back.boxType = .custom
        back.borderWidth = 0
        back.cornerRadius = radius
        back.fillColor = .postGlass
        back.autoresizingMask = [.width, .height]
        content.addSubview(back, positioned: .below, relativeTo: nil)
    }
}
