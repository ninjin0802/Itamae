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
    private let bodyScroll = NSTextView.scrollableTextView()
    let statusScroll = NSTextView.scrollableTextView()
    var body: NSTextView { bodyScroll.documentView as! NSTextView }
    var status: NSTextView { statusScroll.documentView as! NSTextView }

    var onClose: () -> Void = {}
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
        let line = NSBox()
        line.boxType = .separator
        for (field, name) in [(nameField, "名前"), (mailField, "メール")] {
            field.placeholderString = name
            field.setAccessibilityLabel(name)
            field.delegate = self
            field.cell?.isScrollable = true
            field.cell?.wraps = false
        }
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "書き込み欄を閉じる")!,
                             target: self, action: #selector(closeClicked))
        close.isBordered = false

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
        sendButton.title = "送信"
        sendButton.bezelStyle = .push
        sendButton.target = self
        sendButton.action = #selector(submit)

        nameField.nextKeyView = mailField
        mailField.nextKeyView = body
        body.nextKeyView = sendButton

        view = NSView()
        for child in [line, nameField, mailField, close, bodyScroll, statusScroll, spinner, sendButton] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            line.topAnchor.constraint(equalTo: view.topAnchor),
            line.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            nameField.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 10),
            nameField.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            mailField.leadingAnchor.constraint(equalTo: nameField.trailingAnchor, constant: 8),
            mailField.firstBaselineAnchor.constraint(equalTo: nameField.firstBaselineAnchor),
            mailField.widthAnchor.constraint(equalToConstant: 120),
            close.leadingAnchor.constraint(equalTo: mailField.trailingAnchor, constant: 8),
            close.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            close.centerYAnchor.constraint(equalTo: nameField.centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 16),
            bodyScroll.topAnchor.constraint(equalTo: nameField.bottomAnchor, constant: 8),
            bodyScroll.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            bodyScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
            bodyScroll.heightAnchor.constraint(equalToConstant: 96),
            statusScroll.topAnchor.constraint(equalTo: bodyScroll.bottomAnchor, constant: 8),
            statusScroll.leadingAnchor.constraint(equalTo: nameField.leadingAnchor),
            statusScroll.heightAnchor.constraint(equalToConstant: 64),
            statusScroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -10),
            spinner.leadingAnchor.constraint(equalTo: statusScroll.trailingAnchor, constant: 8),
            spinner.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            sendButton.leadingAnchor.constraint(equalTo: spinner.trailingAnchor, constant: 8),
            sendButton.trailingAnchor.constraint(equalTo: bodyScroll.trailingAnchor),
            sendButton.topAnchor.constraint(equalTo: statusScroll.topAnchor),
        ])
        sendButton.setContentHuggingPriority(.required, for: .horizontal)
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

    private var isComposing: Bool {
        body.hasMarkedText() || (view.window?.firstResponder as? NSTextView)?.hasMarkedText() == true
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
        if !isBusy(body), body.string != draft.message { body.string = draft.message }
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
        sendButton.setAccessibilityHelp(blockedReason)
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
