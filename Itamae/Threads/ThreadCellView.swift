import AppKit
import ItamaeCore

struct ThreadRow: Equatable, Sendable {
    let id: ThreadID
    let title: String
    let count, momentum, unread: Int
    var mark: String? = nil

    var detail: String { (mark.map { "\($0)　" } ?? "") + "\(count)レス　勢い \(momentum)" }
    var badge: String { unread > 0 ? "+\(unread)" : "" }
    var spoken: String { "\(title)、" + (mark.map { "\($0)、" } ?? "") + "\(count)レス" + (unread > 0 ? "、新着\(unread)件" : "") }
}

final class ThreadCellView: NSTableCellView {
    let title = NSTextField(wrappingLabelWithString: "")
    let badge = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    private var gap: NSLayoutConstraint!
    private var spoken = ""
    private var accent: String?

    init() {
        super.init(frame: .zero)
        title.isSelectable = false
        title.cell?.truncatesLastVisibleLine = true
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        badge.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)
        badge.setContentHuggingPriority(.required, for: .horizontal)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingTail
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for view in [title, badge, detail] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        gap = badge.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            title.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            gap,
            badge.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            badge.firstBaselineAnchor.constraint(equalTo: title.firstBaselineAnchor),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 3),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: badge.trailingAnchor),
            detail.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9),
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    func show(_ row: ThreadRow, compact: Bool, accent: String? = nil) {
        self.accent = accent
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.lineBreakMode = compact ? .byTruncatingTail : .byWordWrapping
        title.maximumNumberOfLines = compact ? 1 : 2
        title.attributedStringValue = NSAttributedString(string: row.title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .paragraphStyle: style,
        ])
        badge.stringValue = row.badge
        gap.constant = row.badge.isEmpty ? 0 : 10
        detail.stringValue = row.detail
        spoken = row.spoken
        applyColors()
    }

    // 選択中の濃い背景では、強調の色の文字が読めなくなる
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet { applyColors() }
    }

    private func applyColors() {
        let isSelected = backgroundStyle == .emphasized
        let text = NSMutableAttributedString(attributedString: title.attributedStringValue)
        text.addAttribute(.foregroundColor, value: isSelected ? NSColor.alternateSelectedControlTextColor : .labelColor,
                          range: NSRange(location: 0, length: text.length))
        title.attributedStringValue = text
        badge.textColor = isSelected ? .alternateSelectedControlTextColor : .accent(accent)
    }

    override func accessibilityLabel() -> String? { spoken }
    override func accessibilityValue() -> Any? { nil }
    override func accessibilityChildren() -> [Any]? { [] }
}
