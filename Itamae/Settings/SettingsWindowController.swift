import AppKit
import ItamaeCore
import Observation

extension NSColor {
    /// 強調の色はここから取る。nil は macOS の設定に合わせる
    static func accent(_ name: String?) -> NSColor {
        name.flatMap { name in accents.first { $0.name == name }?.color } ?? .controlAccentColor
    }

    // 黄色は白いカードの文字にすると読めないので入れない
    static let accents: [(name: String, title: String, color: NSColor)] = [
        ("blue", "青", .systemBlue), ("purple", "紫", .systemPurple), ("pink", "ピンク", .systemPink),
        ("red", "赤", .systemRed), ("orange", "オレンジ", .systemOrange), ("green", "緑", .systemGreen),
        ("graphite", "グラファイト", .systemGray),
    ]
}

extension Preferences {
    /// 外観は設定画面を開かなくても効くように、起動時から追う
    func followAppearance() -> Task<Void, Never> {
        Task { [weak self] in
            guard let self else { return }
            for await appearance in Observations({ self.appearance }) {
                NSApp.appearance = switch appearance {
                case .auto: nil
                case .light: NSAppearance(named: .aqua)
                case .dark: NSAppearance(named: .darkAqua)
                }
            }
        }
    }
}

final class SettingsWindowController: NSWindowController {
    private struct State: Equatable, Sendable {
        let appearance: Preferences.Appearance
        let fontName: String?
        let fontSize: Double
        let spacing: Preferences.LineSpacing
        let accent: String?
        let compact: Bool
        let position: Preferences.ThreadListPosition
        let sort: ThreadSort
        let ascending: Bool
        let media: Preferences.MediaDisplay
        let notifies: Bool
        let interval: Double
    }

    private static let appearances: [(Preferences.Appearance, String)] = [(.auto, "自動"), (.light, "ライト"), (.dark, "ダーク")]
    private static let spacings: [(Preferences.LineSpacing, String)] = [(.narrow, "狭い"), (.standard, "標準"), (.wide, "広い")]

    private static let mediaDisplays: [(Preferences.MediaDisplay, String)] = [
        (.all, "すべて自動"), (.known, "よく使われる場所だけ自動"), (.none, "自動で出さない"),
    ]

    private let model: AppModel
    private let preferences: Preferences
    private let cookies: HTTPCookieStorage
    /// 自動で確かめるかは Sparkle が覚えるので、こちらには持たない
    private let updater: (any Updating)?
    let tabs = NSTabViewController()
    let appearance = NSPopUpButton(), font = NSPopUpButton(), spacing = NSPopUpButton(), accent = NSPopUpButton()
    let rows = NSPopUpButton(), sort = NSPopUpButton(), direction = NSPopUpButton(), media = NSPopUpButton()
    let position = NSPopUpButton()
    let size = NSStepper()
    let interval = NSSlider()
    let intervalLabel = NSTextField(labelWithString: "")
    let notifies = NSButton(checkboxWithTitle: "自分への返信を通知する", target: nil, action: nil)
    let checksUpdates = NSButton(checkboxWithTitle: "新しい版を自動で確かめる", target: nil, action: nil)
    let sizeLabel = NSTextField(labelWithString: "")
    let logSize = NSTextField(labelWithString: "")
    let deleteLogs = NSButton(title: "ログを削除…", target: nil, action: nil)
    let deleteCookies = NSButton(title: "書き込み用の Cookie を削除", target: nil, action: nil)
    let reset = NSButton(title: "初期設定に戻す", target: nil, action: nil)
    // target がないので、AppDelegate に届く
    let uninstall = NSButton(title: "いたまえを削除…", target: nil, action: #selector(AppDelegate.uninstall(_:)))
    let status = NSTextField(wrappingLabelWithString: "")
    var confirm: (NSAlert) async -> Bool = { _ in false }
    let ng: NGSettings
    let keys: KeySettings

    init(model: AppModel, preferences: Preferences, cookies: HTTPCookieStorage, updater: (any Updating)? = nil) {
        self.updater = updater
        self.model = model
        self.preferences = preferences
        self.cookies = cookies
        ng = NGSettings(model: model, preferences: preferences)
        keys = KeySettings(preferences: preferences)
        super.init(window: nil)
        makeControls()

        tabs.tabStyle = .toolbar
        addTab("表示", "textformat", [
            ("外観", appearance), ("本文のフォント", font), ("文字の大きさ", NSStackView(views: [sizeLabel, size])),
            ("行間", spacing), ("強調の色", accent),
        ])
        addTab("一覧", "list.bullet", [("スレ一覧の位置", position), ("スレ一覧の行の高さ", rows), ("スレの並び順", sort), ("スレの並びの向き", direction)])
        let note = NSTextField(labelWithString: "短くすると 5ch に遮断されることがあります")
        note.textColor = .secondaryLabelColor
        note.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        addTab("レス", "text.bubble", [
            ("画像の自動表示", media), ("自動更新の間隔", NSStackView(views: [interval, intervalLabel])), ("", note),
        ])
        addTab("通知", "bell", [("通知", notifies), ("", checksUpdates)])
        status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 260
        let data = addTab("データ", "internaldrive", [
            ("ログの合計サイズ", NSStackView(views: [logSize, deleteLogs])), ("Cookie", deleteCookies),
            ("設定", reset), ("", status),
        ], height: 260)
        // ほかの操作と間違えないように、線で区切って一番下に置く
        let line = NSBox()
        line.boxType = .separator
        let divider = data.addRow(with: [line])
        divider.mergeCells(in: NSRange(location: 0, length: 2))
        divider.rowAlignment = .none
        divider.cell(at: 0).xPlacement = .fill
        data.addRow(with: [NSGridCell.emptyContentView, uninstall])
        addTab("NG", "nosign", [
            ("隠し方", ng.hiding), ("一覧", ng.scroll), ("登録", ng.addRow), ("", ng.remove),
        ], height: 300)
        let keyTab = NSTabViewItem(viewController: keys)
        keyTab.label = "キー"
        keyTab.image = NSImage(systemSymbolName: "keyboard", accessibilityDescription: "キー")
        tabs.addTabViewItem(keyTab)
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        self.window = window
        confirm = { [weak window] alert in
            guard let window else { return false }
            return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
        }
        ng.confirm = confirm

        show(state)
        showUpdates()
        refreshLogSize()
        Task { [weak self, preferences] in
            for await state in Observations({ Self.state(of: preferences) }) {
                guard let self else { return }
                show(state)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func showWindow(_ sender: Any?) {
        refreshLogSize()
        status.stringValue = ""
        keys.notice.stringValue = ""
        showUpdates()
        super.showWindow(sender)
    }

    static func size(_ bytes: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }

    private var state: State { Self.state(of: preferences) }

    private static func state(of p: Preferences) -> State {
        State(appearance: p.appearance, fontName: p.fontName, fontSize: p.fontSize, spacing: p.lineSpacing,
              accent: p.accent, compact: p.compactRows, position: p.threadListPosition, sort: p.threadSort, ascending: p.threadAscending, media: p.mediaDisplay,
              notifies: p.notifiesReplies, interval: p.refreshInterval)
    }

    private func makeControls() {
        appearance.addItems(withTitles: Self.appearances.map(\.1))
        spacing.addItems(withTitles: Self.spacings.map(\.1))
        rows.addItems(withTitles: ["標準", "詰める"])
        sort.addItems(withTitles: MainWindowController.sorts.map(\.1))

        position.addItems(withTitles: MainWindowController.positions.map(\.1))

        media.addItems(withTitles: Self.mediaDisplays.map(\.1))

        accent.addItem(withTitle: "macOS の設定に合わせる")
        for entry in NSColor.accents {
            accent.addItem(withTitle: entry.title)
            accent.lastItem?.representedObject = entry.name
            accent.lastItem?.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [entry.color]))
        }

        font.addItem(withTitle: "システムフォント")
        let manager = NSFontManager.shared
        for family in manager.availableFontFamilies {
            // 保存するのは、NSFont(name:) で作れる標準の太さの名前
            guard let regular = manager.font(withFamily: family, traits: [], weight: 5, size: 15) else { continue }
            font.menu?.addItem(withTitle: manager.localizedName(forFamily: family, face: nil), action: nil, keyEquivalent: "")
            font.lastItem?.representedObject = regular.fontName
        }
        font.widthAnchor.constraint(equalToConstant: 240).isActive = true

        size.minValue = Preferences.fontSizes.lowerBound
        size.maxValue = Preferences.fontSizes.upperBound
        size.increment = 1
        size.valueWraps = false
        size.setAccessibilityLabel("文字の大きさ")

        interval.minValue = Preferences.refreshIntervals.lowerBound
        interval.maxValue = Preferences.refreshIntervals.upperBound
        interval.numberOfTickMarks = Int(interval.maxValue - interval.minValue) + 1
        interval.allowsTickMarkValuesOnly = true
        interval.widthAnchor.constraint(equalToConstant: 180).isActive = true
        interval.setAccessibilityLabel("自動更新の間隔")

        for control in [appearance, font, spacing, accent, rows, sort, direction, size, media, notifies, interval, position, checksUpdates] as [NSControl] {
            control.target = self
            control.action = #selector(changed(_:))
        }
        for (button, action) in [(deleteLogs, #selector(deleteLogsClicked)), (deleteCookies, #selector(deleteCookiesClicked)),
                                 (reset, #selector(resetClicked))] {
            button.target = self
            button.action = action
        }
    }

    @discardableResult
    private func addTab(_ title: String, _ symbol: String, _ fields: [(String, NSView)], height: CGFloat = 230) -> NSGridView {
        let grid = NSGridView(views: fields.map { field in
            let label = NSTextField(labelWithString: field.0.isEmpty ? "" : "\(field.0):")
            if !field.0.isEmpty { field.1.setAccessibilityLabel(field.0) }
            return [label, field.1]
        })
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.rowSpacing = 10
        grid.translatesAutoresizingMaskIntoConstraints = false
        let pane = NSViewController()
        pane.title = title
        pane.view = NSView(frame: NSRect(x: 0, y: 0, width: 480, height: height))
        pane.preferredContentSize = pane.view.frame.size
        pane.view.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: pane.view.topAnchor, constant: 24),
            grid.centerXAnchor.constraint(equalTo: pane.view.centerXAnchor),
        ])
        let item = NSTabViewItem(viewController: pane)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        tabs.addTabViewItem(item)
        return grid
    }

    private func show(_ state: State) {
        appearance.selectItem(at: Self.appearances.firstIndex { $0.0 == state.appearance } ?? 0)
        font.selectItem(at: state.fontName.map { font.indexOfItem(withRepresentedObject: $0) } ?? 0)
        size.doubleValue = state.fontSize
        sizeLabel.stringValue = "\(Int(state.fontSize)) pt"
        spacing.selectItem(at: Self.spacings.firstIndex { $0.0 == state.spacing } ?? 1)
        accent.selectItem(at: state.accent.map { accent.indexOfItem(withRepresentedObject: $0) } ?? 0)
        rows.selectItem(at: state.compact ? 1 : 0)
        position.selectItem(at: MainWindowController.positions.firstIndex { $0.0 == state.position } ?? 0)
        sort.selectItem(at: MainWindowController.sorts.firstIndex { $0.0 == state.sort } ?? 0)
        direction.removeAllItems()
        direction.addItems(withTitles: MainWindowController.directions(state.sort))
        direction.selectItem(at: state.ascending ? 1 : 0)
        media.selectItem(at: Self.mediaDisplays.firstIndex { $0.0 == state.media } ?? 1)
        notifies.state = state.notifies ? .on : .off
        interval.doubleValue = state.interval
        showInterval(state.interval)
    }

    private func showUpdates() {
        checksUpdates.isEnabled = updater != nil
        checksUpdates.state = updater?.automaticallyChecksForUpdates == true ? .on : .off
    }

    private func showInterval(_ seconds: Double) {
        intervalLabel.stringValue = "\(Int(seconds)) 秒"
        interval.setAccessibilityValueDescription(intervalLabel.stringValue)
    }

    // 変えた項目だけを書く。ほかの項目まで書くと、初期値が保存されてしまう
    @objc private func changed(_ sender: NSControl) {
        switch sender {
        case appearance: preferences.appearance = Self.appearances[appearance.indexOfSelectedItem].0
        case font: preferences.fontName = font.selectedItem?.representedObject as? String
        case size:
            preferences.fontSize = size.doubleValue
            sizeLabel.stringValue = "\(Int(preferences.fontSize)) pt"
        case spacing: preferences.lineSpacing = Self.spacings[spacing.indexOfSelectedItem].0
        case accent: preferences.accent = accent.selectedItem?.representedObject as? String
        case rows: preferences.compactRows = rows.indexOfSelectedItem == 1
        case position: preferences.threadListPosition = MainWindowController.positions[position.indexOfSelectedItem].0
        case sort: preferences.threadSort = MainWindowController.sorts[sort.indexOfSelectedItem].0
        case direction: preferences.threadAscending = direction.indexOfSelectedItem == 1
        case media: preferences.mediaDisplay = Self.mediaDisplays[media.indexOfSelectedItem].0
        case notifies: preferences.notifiesReplies = notifies.state == .on
        case checksUpdates: updater?.automaticallyChecksForUpdates = checksUpdates.state == .on
        case interval:
            preferences.refreshInterval = interval.doubleValue
            showInterval(preferences.refreshInterval)
        default: break
        }
    }

    private func refreshLogSize() {
        let bytes = model.logBytes()
        logSize.stringValue = Self.size(bytes)
        deleteLogs.isEnabled = bytes > 0
    }

    @objc private func deleteLogsClicked() {
        Task { await removeLogs() }
    }

    func removeLogs() async {
        let alert = NSAlert()
        alert.messageText = "ログをすべて削除しますか？"
        alert.informativeText = "\(Self.size(model.logBytes())) のログを削除します。過去ログになったスレは取り直せません。"
        let delete = alert.addButton(withTitle: "削除")
        delete.hasDestructiveAction = true
        // Return を押しただけで消えないようにする
        delete.keyEquivalent = ""
        alert.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        guard await confirm(alert) else { return }
        do {
            try model.removeLogs()
            status.stringValue = "ログを削除しました"
        } catch {
            status.stringValue = "ログを削除できませんでした（\(error.localizedDescription)）"
        }
        refreshLogSize()
    }

    @objc private func deleteCookiesClicked() {
        cookies.cookies?.forEach(cookies.deleteCookie)
        status.stringValue = "Cookie を削除しました"
    }

    @objc private func resetClicked() {
        preferences.reset()
        updater?.automaticallyChecksForUpdates = true
        showUpdates()
    }
}
