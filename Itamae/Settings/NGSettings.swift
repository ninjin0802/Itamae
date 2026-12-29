import AppKit
import ItamaeCore
import Observation

extension NGEntry.Kind {
    var title: String {
        switch self {
        case .id: "ID"
        case .name: "名前"
        case .word: "語句"
        }
    }
}

extension AppModel {
    /// 開いているスレの多くが消える名前は、件数を示して確かめてから登録する
    func addNG(_ entry: NGEntry, confirm: (NSAlert) async -> Bool) async {
        let posts = thread?.posts ?? []
        let same = posts.filter { entry.kind == .name && $0.name == entry.value }
        if same.count * 2 > posts.count {
            let alert = NSAlert()
            alert.messageText = "「\(entry.value)」を NG にしますか？"
            alert.informativeText = "このスレの \(same.count { !ownPosts.contains($0.number) }) 件のレスが隠れます。"
            alert.addButton(withTitle: "NG にする")
            alert.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
            guard await confirm(alert) else { return }
        }
        addNG(entry)
    }
}

/// 設定の「NG」のタブ
@MainActor final class NGSettings: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    private static let kinds: [NGEntry.Kind] = [.id, .name, .word]

    private let model: AppModel
    private let preferences: Preferences
    let hiding = NSPopUpButton(), kind = NSPopUpButton()
    let table = NSTableView()
    let scroll = NSScrollView()
    let field = NSTextField()
    let add = NSButton(title: "追加", target: nil, action: nil)
    let remove = NSButton(title: "削除", target: nil, action: nil)
    private(set) lazy var addRow = NSStackView(views: [kind, field, add])
    var confirm: (NSAlert) async -> Bool = { _ in false }
    private var entries: [NGEntry] = []

    init(model: AppModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
        super.init()
        hiding.addItems(withTitles: ["1行に畳む", "完全に隠す"])
        kind.addItems(withTitles: Self.kinds.map(\.title))
        kind.setAccessibilityLabel("種類")
        field.placeholderString = "ID、名前、語句"
        field.setAccessibilityLabel("登録する文字")
        field.delegate = self
        field.widthAnchor.constraint(equalToConstant: 200).isActive = true
        for (identifier, title, width) in [("kind", "種類", 60.0), ("value", "内容", 240.0)] {
            let column = NSTableColumn(identifier: .init(identifier))
            column.title = title
            column.width = width
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("NG の一覧")
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 320).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 130).isActive = true
        for (control, action) in [(hiding, #selector(changeHiding)), (add, #selector(addClicked)),
                                  (remove, #selector(removeClicked))] as [(NSControl, Selector)] {
            control.target = self
            control.action = action
        }
        add.isEnabled = false
        show(model.ngEntries, hides: preferences.hidesNG)
        Task { [weak self, model, preferences] in
            for await state in Observations({ (entries: model.ngEntries, hides: preferences.hidesNG) }) {
                guard let self else { return }
                show(state.entries, hides: state.hides)
            }
        }
    }

    private func show(_ entries: [NGEntry], hides: Bool) {
        hiding.selectItem(at: hides ? 1 : 0)
        if entries != self.entries {
            self.entries = entries
            table.deselectAll(nil)
            table.reloadData()
        }
        remove.isEnabled = table.selectedRow >= 0
    }

    func text(row: Int, column: Int) -> String {
        column == 0 ? entries[row].kind.title : entries[row].value
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let label = NSTextField(labelWithString: text(row: row, column: tableColumn?.identifier.rawValue == "kind" ? 0 : 1))
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        remove.isEnabled = table.selectedRow >= 0
    }

    func controlTextDidChange(_ notification: Notification) {
        add.isEnabled = !NGEntry(.word, field.stringValue).isBlank
    }

    @objc private func changeHiding() {
        preferences.hidesNG = hiding.indexOfSelectedItem == 1
    }

    @objc private func addClicked() {
        let entry = NGEntry(Self.kinds[kind.indexOfSelectedItem], field.stringValue)
        Task {
            await model.addNG(entry, confirm: confirm)
            guard model.ngEntries.contains(entry) else { return }
            field.stringValue = ""
            add.isEnabled = false
        }
    }

    @objc private func removeClicked() {
        guard entries.indices.contains(table.selectedRow) else { return }
        model.removeNG(entries[table.selectedRow])
    }
}
