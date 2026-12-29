import AppKit

final class CreditsWindowController: NSWindowController {
    static let repository = URL(string: "https://github.com/ninjin0802/Itamae")!

    let source = NSButton(title: "ソースコード", target: nil, action: nil)
    let issues = NSButton(title: "不具合の報告", target: nil, action: nil)
    let fontLicense = NSButton(title: "フォントのライセンス", target: nil, action: nil)
    // BBSPINK のサイトポリシー 3a に合わせ、正式名とリンクを出す
    let pink = NSButton(title: "PINKちゃんねる http://www.bbspink.com/", target: nil, action: nil)
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }

    init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.title = "いたまえについて"
        window.isReleasedWhenClosed = false
        super.init(window: window)

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityLabel("アプリアイコン")
        func label(_ text: String, size: CGFloat = 12, weight: NSFont.Weight = .regular,
                   color: NSColor = .labelColor) -> NSTextField {
            let label = NSTextField(labelWithString: text)
            label.font = .systemFont(ofSize: size, weight: weight)
            label.textColor = color
            label.isSelectable = true
            return label
        }
        source.target = self
        source.action = #selector(openSource)
        issues.target = self
        issues.action = #selector(openIssues)
        fontLicense.target = self
        fontLicense.action = #selector(openFontLicense)
        pink.target = self
        pink.action = #selector(openPink)
        // 使っているライブラリはないので、その一覧は出さない
        let stack = NSStackView(views: [
            icon, label("いたまえ", size: 20, weight: .bold), label(AppInfo.displayVersion),
            label("Copyright (c) 2026 ninjin", color: .secondaryLabelColor),
            label("MIT License", color: .secondaryLabelColor),
            NSStackView(views: [source, issues]),
            label("フォント: Monapo（IPA フォントライセンス v1.0）", size: 11, color: .secondaryLabelColor),
            fontLicense,
            label("5ちゃんねる公式のアプリではありません", size: 11, color: .secondaryLabelColor),
            label("PINKちゃんねる（BBSPINK）の公式アプリでもありません", size: 11, color: .secondaryLabelColor),
            pink,
        ])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 40, bottom: 20, right: 40)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 96),
            icon.heightAnchor.constraint(equalToConstant: 96),
        ])
        // 縦並びでは左右の edgeInsets だけだと長い行が端に接する
        NSLayoutConstraint.activate(stack.arrangedSubviews.map {
            $0.leadingAnchor.constraint(greaterThanOrEqualTo: stack.leadingAnchor, constant: 20)
        })
        window.contentView = stack
        window.setContentSize(stack.fittingSize)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    @objc private func openPink() { openURL(URL(string: "http://www.bbspink.com/")!) }

    @objc private func openFontLicense() { openURL(AsciiArtFont.license) }

    @objc private func openSource() { openURL(Self.repository) }

    @objc private func openIssues() { openURL(Self.repository.appending(path: "issues")) }
}
