import AppKit

/// 投稿の確認画面。同意は押したときだけで、`Return` と `Esc` はやめる
final class ConfirmSheet: NSPanel, NSTextViewDelegate {
    private let scroll = NSTextView.scrollableTextView()
    var text: NSTextView { scroll.documentView as! NSTextView }
    let cancelButton = NSButton(title: "やめる", target: nil, action: nil)
    let agreeButton = NSButton(title: "同意して書き込む", target: nil, action: nil)
    var onClose: ((Bool) -> Void)?

    init(message: String) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 480, height: 380), styleMask: [.titled],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // シートが出ていても終了できるようにする。送信中は AppDelegate が確かめる
        preventsApplicationTerminationWhenModal = false
        title = "書き込み確認"

        let heading = NSTextField(labelWithString: "書き込み確認")
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        scroll.borderType = .bezelBorder
        text.delegate = self
        text.isEditable = false
        text.isRichText = false
        text.font = .systemFont(ofSize: 13)
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.string = message
        text.setAccessibilityLabel("確認の内容")
        cancelButton.keyEquivalent = "\r"
        cancelButton.target = self
        cancelButton.action = #selector(cancel)
        agreeButton.target = self
        agreeButton.action = #selector(agree)

        let content = NSView()
        for child in [heading, scroll, agreeButton, cancelButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 480),
            content.heightAnchor.constraint(equalToConstant: 380),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: cancelButton.topAnchor, constant: -16),
            cancelButton.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            cancelButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            agreeButton.trailingAnchor.constraint(equalTo: cancelButton.leadingAnchor, constant: -12),
            agreeButton.firstBaselineAnchor.constraint(equalTo: cancelButton.firstBaselineAnchor),
        ])
        contentView = content
        initialFirstResponder = cancelButton
    }

    override func cancelOperation(_ sender: Any?) { answer(false) }

    // 本文にフォーカスがあると、Esc を本文が受け取る
    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        answer(false)
        return true
    }

    @objc private func cancel() { answer(false) }

    @objc private func agree() { answer(true) }

    private func answer(_ agreed: Bool) {
        guard let onClose else { return }
        self.onClose = nil
        sheetParent?.endSheet(self)
        onClose(agreed)
    }
}
