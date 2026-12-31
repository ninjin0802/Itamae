import AppKit
import ItamaeCore
import Observation

/// 新しいスレを立てるシート。送るのはボタンと `⌘Return` だけ
final class NewThreadSheet: NSPanel, NSTextViewDelegate, NSTextFieldDelegate {
    private static let unknownResult = "スレを立てられたか分かりません。一覧を更新して確かめてください。"

    private let model: AppModel
    let board: Board
    let heading: NSTextField
    let subjectField = NSTextField()
    let nameField = NSTextField()
    let mailField = NSTextField()
    let rulesButton = NSButton(title: "板のルールを見る", target: nil, action: nil)
    let closeButton = NSButton(title: "閉じる", target: nil, action: nil)
    let sendButton = NSButton(title: "スレを立てる", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let bodyScroll = NSTextView.scrollableTextView()
    private let statusScroll = NSTextView.scrollableTextView()
    var body: NSTextView { bodyScroll.documentView as! NSTextView }
    var status: NSTextView { statusScroll.documentView as! NSTextView }

    var onClose: () -> Void = {}
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var present: (NSWindow, ConfirmSheet) -> Void = { $0.beginSheet($1) }
    var announce: (String) -> Void = { message in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
    private(set) var confirm: ConfirmSheet?
    private var shownPosting = PostingState.idle
    private var watching: Task<Void, Never>?

    init(model: AppModel, board: Board) {
        self.model = model
        self.board = board
        heading = NSTextField(labelWithString: board.name)
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 480), styleMask: [.titled],
                   backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        // シートが出ていても終了できるようにする。送信中は AppDelegate が確かめる
        preventsApplicationTerminationWhenModal = false
        title = "新しいスレを立てる"
        build()
        let draft = model.threadDraft(for: board)
        subjectField.stringValue = draft.subject
        nameField.stringValue = draft.name
        mailField.stringValue = draft.mail
        body.string = draft.message
        apply()
        watching = Task { [weak self, model, board] in
            for await _ in Observations({ model.creation(for: board) }) {
                guard let self else { return }
                apply()
            }
        }
    }

    private func build() {
        heading.font = .systemFont(ofSize: 20, weight: .bold)
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for (field, name) in [(subjectField, "題名"), (nameField, "名前"), (mailField, "メール")] {
            field.placeholderString = name
            field.setAccessibilityLabel(name)
            field.delegate = self
            field.cell?.isScrollable = true
            field.cell?.wraps = false
        }
        bodyScroll.borderType = .bezelBorder
        body.delegate = self
        body.font = .systemFont(ofSize: 13)
        body.textContainerInset = NSSize(width: 3, height: 5)
        body.isRichText = false
        body.importsGraphics = false
        body.allowsUndo = true
        // 打った文字を勝手に置き換えない
        body.isAutomaticQuoteSubstitutionEnabled = false
        body.isAutomaticDashSubstitutionEnabled = false
        body.isAutomaticTextReplacementEnabled = false
        body.setAccessibilityLabel("本文")

        statusScroll.drawsBackground = false
        statusScroll.autohidesScrollers = true
        status.delegate = self
        status.isEditable = false
        status.isRichText = false
        status.drawsBackground = false
        status.font = .systemFont(ofSize: 12)
        status.textColor = .labelColor
        status.setAccessibilityLabel("スレ立ての状況")

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel("送信中")
        for (button, action) in [(rulesButton, #selector(showRules)), (closeButton, #selector(closeSheet)),
                                 (sendButton, #selector(submit))] {
            button.target = self
            button.action = action
        }
        sendButton.keyEquivalent = "\r"
        sendButton.keyEquivalentModifierMask = .command

        subjectField.nextKeyView = nameField
        nameField.nextKeyView = mailField
        mailField.nextKeyView = body
        body.nextKeyView = sendButton
        initialFirstResponder = subjectField

        let content = NSView()
        for child in [heading, rulesButton, subjectField, nameField, mailField, bodyScroll, statusScroll, spinner,
                      closeButton, sendButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 520),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            heading.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: rulesButton.leadingAnchor, constant: -12),
            rulesButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            rulesButton.centerYAnchor.constraint(equalTo: heading.centerYAnchor),
            subjectField.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 16),
            subjectField.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            subjectField.trailingAnchor.constraint(equalTo: rulesButton.trailingAnchor),
            nameField.topAnchor.constraint(equalTo: subjectField.bottomAnchor, constant: 8),
            nameField.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            mailField.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 8),
            mailField.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
            mailField.widthAnchor.constraint(equalToConstant: 160),
            mailField.trailingAnchor.constraint(equalTo: subjectField.trailingAnchor),
            bodyScroll.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 8),
            bodyScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            bodyScroll.trailingAnchor.constraint(equalTo: subjectField.trailingAnchor),
            bodyScroll.heightAnchor.constraint(equalToConstant: 200),
            statusScroll.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor, constant: 8),
            statusScroll.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            statusScroll.trailingAnchor.constraint(equalTo: subjectField.trailingAnchor),
            statusScroll.heightAnchor.constraint(equalToConstant: 64),
            sendButton.topAnchor.constraint(equalTo: statusScroll.bottomAnchor, constant: 12),
            sendButton.trailingAnchor.constraint(equalTo: subjectField.trailingAnchor),
            sendButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            closeButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -12),
            closeButton.firstBaselineAnchor.constraint(equalTo: sendButton.firstBaselineAnchor),
            spinner.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -12),
            spinner.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
        ])
        contentView = content
        setContentSize(content.fittingSize)
    }

    // MARK: - 入力

    private var isComposing: Bool {
        body.hasMarkedText() || (firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    /// 送れない理由。送れるときは nil
    private var blockedReason: String? {
        switch model.creation(for: board) {
        case .sending: return "送信中です"
        case .confirm: return "確認の画面で選んでください"
        case .idle, .failed, .unknown: break
        }
        func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
        if isBlank(subjectField.stringValue) { return "題名を入力してください" }
        return isBlank(body.string) ? "本文を入力してください" : nil
    }

    var canSend: Bool { !isComposing && blockedReason == nil }

    @objc func submit() {
        guard canSend else { return }
        save()
        Task.immediate { await model.createThread(on: board) }
        apply()
    }

    private func save() {
        model.setThreadDraft(ThreadDraft(subject: subjectField.stringValue, name: nameField.stringValue,
                                         mail: mailField.stringValue, message: body.string), for: board)
    }

    func textDidChange(_ notification: Notification) { controlTextDidChange(notification) }

    func controlTextDidChange(_ notification: Notification) {
        save()
        refresh()
    }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(cancelOperation(_:)): closeSheet()
        case #selector(insertTab(_:)): selectKeyView(following: textView)
        case #selector(insertBacktab(_:)): selectKeyView(preceding: textView)
        default: return false
        }
        return true
    }

    // 変換中の Esc は入力欄が受け取るので、ここには来ない
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        closeSheet()
        return true
    }

    override func cancelOperation(_ sender: Any?) { closeSheet() }

    @objc private func showRules() {
        if let url = URL(string: "https://\(board.host)/\(board.directory)/") { openURL(url) }
    }

    @objc private func closeSheet() {
        guard model.creation(for: board) != .sending else { return }
        model.dismissThread()
        save()
        finish()
    }

    private func finish() {
        watching?.cancel()
        sheetParent?.endSheet(self)
        onClose()
        onClose = {}
    }

    // MARK: - 状況

    private func apply() {
        let posting = model.creation(for: board)
        if posting != shownPosting {
            // 成功のときだけ、本文が消えて何もない状態に戻る
            if posting == .idle, model.threadDraft(for: board).message.isEmpty {
                shownPosting = posting
                announce("スレを立てました")
                finish()
                return
            }
            switch posting {
            case .sending: announce("送信中…")
            case .failed(let reason): announce(reason)
            case .unknown: announce(Self.unknownResult)
            case .idle, .confirm: break
            }
            shownPosting = posting
        }
        refresh()
        showConfirm()
    }

    private func refresh() {
        let posting = model.creation(for: board)
        let message = switch posting {
        case .sending: "送信中…"
        case .failed(let reason): reason
        case .unknown: Self.unknownResult
        case .idle, .confirm: ""
        }
        if status.string != message {
            status.string = message
            status.scroll(.zero)
        }
        let isBusy = switch posting {
        case .sending, .confirm: true
        case .idle, .failed, .unknown: false
        }
        for field in [subjectField, nameField, mailField] { field.isEditable = !isBusy }
        body.isEditable = !isBusy
        if posting == .sending { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        closeButton.isEnabled = posting != .sending
        sendButton.isEnabled = blockedReason == nil
        sendButton.setAccessibilityHelp(blockedReason)
    }

    // MARK: - 確認画面

    private func showConfirm() {
        guard confirm == nil, case .confirm(let message, _) = model.creation(for: board) else { return }
        let sheet = ConfirmSheet(message: message)
        sheet.agreeButton.title = "同意してスレを立てる"
        sheet.onClose = { [weak self] agreed in
            guard let self else { return }
            confirm = nil
            if agreed { Task.immediate { await model.confirmThread(on: board) } } else { model.cancelThread(on: board) }
            apply()
        }
        confirm = sheet
        present(self, sheet)
    }
}
