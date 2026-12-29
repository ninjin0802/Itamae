import AppKit
import ItamaeCore
import Observation

/// レスの列の下の書き込み欄。閉じていても、確認画面を出すために状態を見続ける
final class ComposeViewController: NSViewController, NSTextViewDelegate, NSTextFieldDelegate {
    private struct State: Sendable {
        let id: ThreadID?
        let isGone: Bool
        let posting: PostingState
        let draft: Draft?
    }

    private static let goneReason = "このスレは過去ログになったため、書き込めません"
    private static let unknownResult = "書き込めたか分かりません。スレを更新して確かめてください。"

    private let model: AppModel
    let nameField = NSTextField()
    let mailField = NSTextField()
    let sendButton = NSButton()
    private let spinner = NSProgressIndicator()
    let placeholder = NSTextField(labelWithString: "本文を入力")
    private var bodyHeight, statusHeight: NSLayoutConstraint!
    private let bodyScroll = NSTextView.scrollableTextView()
    let statusScroll = NSTextView.scrollableTextView()
    var body: NSTextView { bodyScroll.documentView as! NSTextView }
    var status: NSTextView { statusScroll.documentView as! NSTextView }

    var onClose: () -> Void = {}
    /// 欄の高さが変わったかもしれないときに呼ぶ
    var onResize: () -> Void = {}
    /// 返信できるかが変わったかもしれないときに呼ぶ
    var onReplyabilityChange: () -> Void = {}
    var present: (NSWindow, ConfirmSheet) -> Void = { $0.beginSheet($1) }
    var announce: (String) -> Void = { message in
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }
    private(set) var sheet: ConfirmSheet?
    private var sheetID: ThreadID?
    private var shownID: ThreadID?
    private var shownPosting = PostingState.idle

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func loadView() {
        for (field, name) in [(nameField, "名前"), (mailField, "メール")] {
            field.placeholderString = name
            field.setAccessibilityLabel(name)
            field.delegate = self
            field.isBordered = false
            field.drawsBackground = false
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.cell?.isScrollable = true
            field.cell?.wraps = false
        }
        let line = NSBox()
        line.boxType = .separator
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "書き込み欄を閉じる")!,
                             target: self, action: #selector(closeClicked))
        close.isBordered = false

        bodyScroll.borderType = .noBorder
        bodyScroll.drawsBackground = false
        bodyScroll.autohidesScrollers = true
        body.drawsBackground = false
        body.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(bodyEdited),
                                               name: NSTextStorage.didProcessEditingNotification, object: body.textStorage)
        // 取り消しとやり直しは `textDidChange` が届かず、下書きが古いままだと本文が戻される
        for name in [Notification.Name.NSUndoManagerDidUndoChange, .NSUndoManagerDidRedoChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(bodyUndone), name: name, object: nil)
        }
        body.font = .systemFont(ofSize: 13)
        body.textContainerInset = NSSize(width: 0, height: 6)
        body.isRichText = false
        body.importsGraphics = false
        body.allowsUndo = true
        // 打った文字を勝手に置き換えない
        body.isAutomaticQuoteSubstitutionEnabled = false
        body.isAutomaticDashSubstitutionEnabled = false
        body.isAutomaticTextReplacementEnabled = false
        body.setAccessibilityLabel("本文")
        body.setAccessibilityPlaceholderValue("本文を入力")
        placeholder.font = body.font
        placeholder.textColor = .placeholderTextColor
        placeholder.setAccessibilityElement(false)

        statusScroll.drawsBackground = false
        statusScroll.autohidesScrollers = true
        statusScroll.isHidden = true
        status.delegate = self
        status.isEditable = false
        status.isRichText = false
        status.drawsBackground = false
        status.font = .systemFont(ofSize: 12)
        status.textColor = .labelColor

        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityLabel("送信中")
        sendButton.image = NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "送信")
        sendButton.imagePosition = .imageOnly
        sendButton.bezelStyle = .push
        sendButton.borderShape = .circle
        sendButton.setAccessibilityLabel("送信")
        sendButton.target = self
        sendButton.action = #selector(submit)

        nameField.nextKeyView = mailField
        mailField.nextKeyView = body
        body.nextKeyView = sendButton

        let content = NSView()
        let glass = NSGlassEffectView()
        glass.cornerRadius = 16
        glass.contentView = content
        glass.backContent(content, radius: 16)
        view = glass
        content.translatesAutoresizingMaskIntoConstraints = false
        // 本文の欄の後ろに置き、クリックは本文の欄が受ける
        for child in [nameField, line, mailField, close, placeholder, bodyScroll, statusScroll, spinner, sendButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
        }
        bodyHeight = bodyScroll.heightAnchor.constraint(equalToConstant: 28)
        statusHeight = statusScroll.heightAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: glass.topAnchor),
            content.bottomAnchor.constraint(equalTo: glass.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
            nameField.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            nameField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            line.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 8),
            line.widthAnchor.constraint(equalToConstant: 1),
            line.heightAnchor.constraint(equalToConstant: 12),
            line.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            mailField.leadingAnchor.constraint(equalTo: line.trailingAnchor, constant: 8),
            mailField.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
            mailField.widthAnchor.constraint(equalToConstant: 120),
            close.leadingAnchor.constraint(equalTo: mailField.trailingAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            close.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 16),
            bodyScroll.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 4),
            // 本文の欄は行の左右に 5 pt の余白を持つので、名前の文字にそろえる
            bodyScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 11),
            bodyScroll.trailingAnchor.constraint(equalTo: spinner.leadingAnchor, constant: -4),
            bodyHeight,
            placeholder.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            placeholder.topAnchor.constraint(equalTo: bodyScroll.topAnchor, constant: 6),
            spinner.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -6),
            spinner.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            sendButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            sendButton.bottomAnchor.constraint(equalTo: bodyScroll.bottomAnchor),
            sendButton.widthAnchor.constraint(equalToConstant: 28),
            sendButton.heightAnchor.constraint(equalToConstant: 28),
            statusScroll.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor),
            statusScroll.leadingAnchor.constraint(equalTo: bodyScroll.leadingAnchor),
            statusScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            statusScroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -8),
            statusHeight,
        ])
    }

    // 幅が変わると行の折り返しも変わる
    override func viewDidLayout() {
        super.viewDidLayout()
        fit()
        onResize()
    }

    /// 本文と状況の欄の高さを内容に合わせる。本文は8行まで、状況は 64 pt まで
    private func fit() {
        let inset = body.textContainerInset.height * 2
        let text = max(height(of: body, lines: 8), ceil(NSLayoutManager().defaultLineHeight(for: body.font!)))
        if bodyHeight.constant != text + inset {
            bodyHeight.constant = text + inset
            body.scrollRangeToVisible(body.selectedRange())
        }
        let message = statusScroll.isHidden ? 0 : min(64, height(of: status, lines: .max))
        if statusHeight.constant != message { statusHeight.constant = message }
    }

    private func height(of textView: NSTextView, lines limit: Int) -> CGFloat {
        guard let layout = textView.textLayoutManager else { return 0 }
        var count = 0, bottom: CGFloat = 0
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location,
                                            options: [.ensuresLayout, .ensuresExtraLineFragment]) { fragment in
            for line in fragment.textLineFragments where count < limit {
                count += 1
                bottom = fragment.layoutFragmentFrame.minY + line.typographicBounds.maxY
            }
            return count < limit
        }
        return ceil(bottom)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, model] in
            for await state in Observations({
                State(id: model.thread?.id, isGone: model.thread?.isGone ?? false, posting: model.posting,
                      draft: model.thread.map { model.draft(for: $0.id) })
            }) {
                guard let self else { return }
                update(state)
            }
        }
    }

    // MARK: - 入力

    func focus() {
        load()
        view.window?.makeFirstResponder(body)
        refresh()
    }

    var isComposing: Bool {
        body.hasMarkedText() || (view.window?.firstResponder as? NSTextView)?.hasMarkedText() == true
    }

    var canReply: Bool {
        guard let thread = model.thread, !thread.isGone, !isComposing else { return false }
        return switch model.posting {
        case .sending, .confirm: false
        case .idle, .failed, .unknown: true
        }
    }

    /// `>>番号` の行と引用を、カーソル（文字を選んでいれば、その後ろ）に入れる
    func reply(to number: Int, quoting quote: String) {
        func isBlank(_ line: String) -> Bool { line.trimmingCharacters(in: .whitespaces).isEmpty }
        var lines = quote.components(separatedBy: "\n").drop(while: isBlank)
        while lines.last.map(isBlank) == true { lines.removeLast() }
        let quoted = lines.map { isBlank($0) ? ">\n" : "> \($0)\n" }.joined()
        let at = NSMaxRange(body.selectedRange())
        let isLineStart = at == 0 || (body.string as NSString).character(at: at - 1) == 10
        // 打った文字や前の返信と、取り消しをまとめない
        body.breakUndoCoalescing()
        body.setSelectedRange(NSRange(location: at, length: 0))
        body.insertText((isLineStart ? "" : "\n") + ">>\(number)\n" + quoted, replacementRange: body.selectedRange())
        body.breakUndoCoalescing()
    }

    /// 送れない理由。送れるときは nil
    private var blockedReason: String? {
        if model.thread?.isGone == true { return Self.goneReason }
        switch model.posting {
        case .sending: return "送信中です"
        case .confirm: return "確認の画面で選んでください"
        case .idle, .failed, .unknown: break
        }
        return body.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "本文を入力してください" : nil
    }

    var canSend: Bool {
        shownID != nil && shownID == model.thread?.id && !isComposing && blockedReason == nil
    }

    @objc func submit() {
        guard canSend else { return }
        save()
        Task.immediate { await model.submitDraft() }
    }

    private func save() {
        guard let shownID else { return }
        model.setDraft(Draft(name: nameField.stringValue, mail: mailField.stringValue, message: body.string), for: shownID)
    }

    /// 表示中のスレの下書きを入力欄に出す。同じ内容なら触らず、カーソルを動かさない
    private func load() {
        let isSameThread = shownID == model.thread?.id
        if !isSameThread {
            // 変換中の文字はまだ下書きにないので、入れ替える前に確定して元のスレに残す
            for case let editor as NSTextView in [body, nameField.currentEditor(), mailField.currentEditor()]
            where editor.hasMarkedText() {
                editor.unmarkText()
                editor.inputContext?.discardMarkedText()
                save()
            }
            shownID = model.thread?.id
            body.undoManager?.removeAllActions()
        }
        // 変換中の欄は触らない。ほかの欄は直さないと、送った本文が下書きに書き戻る
        func isBusy(_ editor: NSText?) -> Bool { isSameThread && (editor as? NSTextView)?.hasMarkedText() == true }
        let draft = shownID.map { model.draft(for: $0) } ?? Draft(name: "", mail: "", message: "")
        for (field, value) in [(nameField, draft.name), (mailField, draft.mail)]
        where !isBusy(field.currentEditor()) && field.stringValue != value {
            field.stringValue = value
        }
        if !isBusy(body), body.string != draft.message {
            body.string = draft.message
            // 前の内容の取り消しが残ると、⌘Z が範囲の外を指して落ちる
            body.undoManager?.removeAllActions()
        }
    }

    // 変換中の文字は `textDidChange` が届かないので、文字の入れ物の変化で見る
    @objc private func bodyEdited() {
        placeholder.isHidden = body.textStorage?.length != 0
        // 変化の通知の中では配置を調べない
        Task {
            fit()
            onReplyabilityChange()
        }
    }

    @objc private func bodyUndone(_ notification: Notification) {
        guard notification.object as? UndoManager === body.undoManager, !body.hasMarkedText() else { return }
        save()
        refresh()
    }

    func textDidChange(_ notification: Notification) {
        save()
        refresh()
    }

    func controlTextDidChange(_ notification: Notification) { save() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(cancelOperation(_:)):
            onClose()
        case #selector(insertTab(_:)):
            view.window?.selectKeyView(following: textView)
        case #selector(insertBacktab(_:)):
            view.window?.selectKeyView(preceding: textView)
        default:
            return false
        }
        return true
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(cancelOperation(_:)) else { return false }
        onClose()
        return true
    }

    override func cancelOperation(_ sender: Any?) { onClose() }

    @objc private func closeClicked() { onClose() }

    // MARK: - 状況

    private func update(_ state: State) {
        let isSameThread = state.id == shownID
        // 観測の値は古いことがあるので、下書きは読み直す
        load()
        refresh()
        if isSameThread, state.posting != shownPosting {
            switch state.posting {
            case .sending: announce("送信中…")
            case .failed(let reason): announce(reason)
            case .unknown: announce(Self.unknownResult)
            case .idle where shownPosting == .sending: announce("書き込みました")
            case .idle, .confirm: break
            }
        }
        shownPosting = state.posting
        showConfirm()
    }

    private func refresh() {
        let result: String? = switch model.posting {
        case .sending: "送信中…"
        case .failed(let reason): reason
        case .unknown: Self.unknownResult
        case .idle, .confirm: nil
        }
        let gone = model.thread?.isGone == true ? Self.goneReason : nil
        let message = [result, gone].compactMap(\.self).joined(separator: "\n")
        statusScroll.isHidden = message.isEmpty
        if status.string != message {
            status.string = message
            status.scroll(.zero)
        }
        if case .failed = model.posting {
            status.setAccessibilityLabel("送信できなかった理由")
        } else {
            status.setAccessibilityLabel("書き込みの状況")
        }
        if model.posting == .sending { spinner.startAnimation(nil) } else { spinner.stopAnimation(nil) }
        sendButton.isEnabled = blockedReason == nil
        sendButton.bezelColor = sendButton.isEnabled ? .controlAccentColor : nil
        fit()
        sendButton.setAccessibilityHelp(blockedReason)
        onReplyabilityChange()
    }

    // MARK: - 確認画面

    // 送ったスレを開いている間だけ出す
    private func showConfirm() {
        let message: String? = if case .confirm(let message, _) = model.posting { message } else { nil }
        if let sheet, message == nil || sheetID != shownID {
            self.sheet = nil
            sheet.sheetParent?.endSheet(sheet)
        }
        guard sheet == nil, let message, let id = shownID, let window = view.window else { return }
        let sheet = ConfirmSheet(message: message)
        sheet.onClose = { [weak self] agreed in
            guard let self else { return }
            self.sheet = nil
            guard model.thread?.id == id else { return }
            if agreed { Task.immediate { await model.confirmPost() } } else { model.cancelPost() }
        }
        self.sheet = sheet
        sheetID = id
        present(window, sheet)
    }
}
