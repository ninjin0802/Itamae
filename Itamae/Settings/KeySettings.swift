import AppKit
import Observation

/// 「キーボード操作」の設定がオフでも Tab で選べて、Return でも押せる欄
private final class KeyField: NSButton {
    var onResign: () -> Void = {}
    override var canBecomeKeyView: Bool { true }

    override func becomeFirstResponder() -> Bool {
        scrollToVisible(bounds)
        return super.becomeFirstResponder()
    }

    override func resignFirstResponder() -> Bool {
        onResign()
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if [36, 76].contains(event.keyCode) { performClick(nil) } else { super.keyDown(with: event) }
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// 設定の「キー」のタブ
final class KeySettings: NSViewController {
    private let preferences: Preferences
    private(set) var fields: [Command: NSButton] = [:]
    /// キーを待っている操作
    private(set) var recording: Command?
    private(set) var monitor: Any?
    let notice = NSTextField(wrappingLabelWithString: "")
    let reset = NSButton(title: "すべて初期に戻す", target: nil, action: nil)

    init(preferences: Preferences) {
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
        title = "キー"
        preferredContentSize = NSSize(width: 480, height: 420)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func loadView() {
        view = NSView(frame: NSRect(origin: .zero, size: preferredContentSize))
        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 6
        for (heading, commands) in Command.sections {
            let label = NSTextField(labelWithString: heading)
            label.font = .boldSystemFont(ofSize: NSFont.systemFontSize)
            let row = grid.addRow(with: [label])
            row.mergeCells(in: NSRange(location: 0, length: 2))
            row.topPadding = fields.isEmpty ? 0 : 10
            row.cell(at: 0).xPlacement = .leading
            for command in commands {
                let field = KeyField(title: "", target: self, action: #selector(toggle(_:)))
                field.identifier = NSUserInterfaceItemIdentifier(command.rawValue)
                field.widthAnchor.constraint(equalToConstant: 170).isActive = true
                field.onResign = { [weak self] in if self?.recording == command { self?.stop() } }
                fields[command] = field
                grid.addRow(with: [NSTextField(labelWithString: command.name), field])
            }
        }
        grid.column(at: 0).width = 200
        grid.translatesAutoresizingMaskIntoConstraints = false
        let document = FlippedView()
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(grid)
        let scroll = NSScrollView()
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        notice.textColor = .secondaryLabelColor
        reset.target = self
        reset.action = #selector(resetClicked)
        for child in [scroll, notice, reset] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor, constant: 12),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: notice.topAnchor, constant: -10),
            // 左端は操作の名前、右端はキーの欄にそろえる
            notice.leadingAnchor.constraint(equalTo: grid.leadingAnchor),
            notice.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            notice.heightAnchor.constraint(equalToConstant: 17),
            notice.bottomAnchor.constraint(equalTo: reset.topAnchor, constant: -10),
            reset.trailingAnchor.constraint(equalTo: grid.trailingAnchor),
            reset.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: 8),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -8),
            grid.centerXAnchor.constraint(equalTo: document.centerXAnchor),
        ])
        for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(windowLeft(_:)), name: name, object: nil)
        }
        show()
        Task { [weak self, preferences] in
            for await _ in Observations({ preferences.shortcutOverrides }) {
                guard let self else { return }
                show()
            }
        }
    }

    override func viewWillDisappear() {
        super.viewWillDisappear()
        stop()
    }

    private func show() {
        guard isViewLoaded else { return }
        let keys = preferences.shortcuts
        for (command, field) in fields {
            let key = keys[command]?.display ?? "なし"
            field.title = recording == command ? "キーを押してください" : key
            field.setAccessibilityLabel("\(command.name)、\(field.title)")
        }
    }

    private func say(_ message: String) {
        notice.stringValue = message
        NSAccessibility.post(element: notice, notification: .announcementRequested,
                             userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    @objc private func toggle(_ sender: NSButton) {
        guard let command = sender.identifier.flatMap({ Command(rawValue: $0.rawValue) }) else { return }
        let wasRecording = recording == command
        stop()
        notice.stringValue = ""
        guard !wasRecording else { return }
        recording = command
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] in
            guard let self else { return $0 }
            return handle($0)
        }
        show()
    }

    func stop() {
        monitor.map(NSEvent.removeMonitor)
        monitor = nil
        recording = nil
        show()
    }

    /// キーを待っている間の入力。nil を返した入力は、メニューにも画面にも渡らない
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let command = recording, let field = fields[command] else { return event }
        guard event.type == .keyDown else {
            // 欄の上なら、ボタンの動きでやめる
            if event.windowNumber != field.window?.windowNumber || !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
                stop()
            }
            return event
        }
        guard event.windowNumber == field.window?.windowNumber else { return event }
        // 欄を押したキーの押しっぱなし
        if event.isARepeat { return nil }
        let bare = event.modifierFlags.isDisjoint(with: [.control, .option, .shift, .command])
        if bare, event.keyCode == 53 {
            stop()
        } else if bare, [51, 117].contains(event.keyCode) {
            preferences.setShortcut(nil, for: command)
            notice.stringValue = ""
            stop()
        } else {
            record(Shortcut(event: event), for: command)
        }
        return nil
    }

    private func record(_ shortcut: Shortcut?, for command: Command) {
        guard let shortcut, shortcut.isAllowed else {
            let flags = shortcut?.modifiers ?? []
            return say(!flags.isDisjoint(with: [.control, .option]) ? "⌥ や ⌃ は、⌘ と組み合わせてください（入力や編集とぶつかります）"
                       : flags.contains(.shift) ? "⇧ は、⌘ と組み合わせてください（文字の入力とぶつかります）"
                       : "このキーは使えません")
        }
        let used = preferences.shortcuts.first { $0.key != command && $0.value == shortcut }
            .map { "「\($0.key.name)」" } ?? shortcut.reservedUse(in: NSApp.mainMenu)
        if let used { return say("\(shortcut.display) は\(used == "macOS" ? " macOS " : used)で使っています") }
        preferences.setShortcut(shortcut, for: command)
        notice.stringValue = ""
        stop()
    }

    @objc private func windowLeft(_ notification: Notification) {
        if notification.object as? NSWindow === view.window { stop() }
    }

    @objc private func resetClicked() {
        stop()
        notice.stringValue = ""
        preferences.shortcutOverrides = [:]
        show()
    }
}
