import AppKit
import ItamaeCore
import Observation

final class ThreadListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private struct State: Sendable {
        let selection: SidebarItem?
        let rows: [ThreadRow]
        let openID: ThreadID?
        let compact, isLoading, isFiltering: Bool
        let accent: String?
    }

    private let model: AppModel
    private let preferences: Preferences
    let table = NSTableView()
    let delay = SelectionDelay()
    let placeholder = NSTextField(wrappingLabelWithString: "")
    private(set) var rows: [ThreadRow] = []
    private var compact = false
    private var accent: String?
    private var selection: SidebarItem?
    /// キーで選んで、まだ開いていない行
    private var pending: ThreadID?
    private var isSyncing = false

    init(model: AppModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func loadView() {
        table.addTableColumn(NSTableColumn())
        table.headerView = nil
        table.style = .inset
        table.usesAutomaticRowHeights = true
        table.intercellSpacing = NSSize(width: 0, height: 4)
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("スレ一覧")
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        placeholder.alignment = .center
        placeholder.textColor = .secondaryLabelColor
        placeholder.isSelectable = false
        view = NSView()
        for child in [scroll, placeholder] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            placeholder.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            placeholder.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            placeholder.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, model, preferences] in
            for await state in Observations({
                State(selection: model.selection,
                      rows: model.threads.map {
                          ThreadRow(id: $0.id, title: $0.title, count: $0.count, momentum: model.momentum($0),
                                    unread: model.unread($0) ?? 0,
                                    mark: model.selection == .saved ? model.mark($0.id) : nil)
                      },
                      openID: model.thread?.id, compact: preferences.compactRows, isLoading: model.isLoading,
                      isFiltering: !model.filter.isEmpty, accent: preferences.accent)
            }) {
                guard let self else { return }
                render(state)
            }
        }
    }

    private func render(_ state: State) {
        isSyncing = true
        defer { isSyncing = false }
        if state.rows != rows || state.compact != compact || state.accent != accent {
            accent = state.accent
            rows = state.rows
            compact = state.compact
            table.reloadData()
        }
        if state.selection != selection {
            delay.cancel()
            pending = nil
        }
        if let index = rows.firstIndex(where: { $0.id == pending ?? state.openID }) {
            table.selectRowIndexes([index], byExtendingSelection: false)
        } else {
            table.deselectAll(nil)
        }
        if state.selection != selection {
            selection = state.selection
            if let scroll = table.enclosingScrollView {
                scroll.contentView.scroll(to: NSPoint(x: 0, y: -scroll.contentInsets.top))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        }
        placeholder.stringValue = Self.placeholder(state)
        placeholder.isHidden = placeholder.stringValue.isEmpty
    }

    private static func placeholder(_ state: State) -> String {
        guard let selection = state.selection else { return "左の一覧から板を選んでください" }
        if !state.rows.isEmpty { return "" }
        if state.isFiltering { return "一致するスレはありません" }
        if state.isLoading { return "読み込んでいます…" }
        return selection == .saved ? "保存済みのスレはありません" : "スレがありません"
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cell = ThreadCellView()
        cell.show(rows[row], compact: compact, accent: accent)
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncing, rows.indices.contains(table.selectedRow) else { return }
        let id = rows[table.selectedRow].id
        pending = id
        // クリックはすぐに始めて、開くスレが決まる前に画面の更新で選択が戻らないようにする
        delay.run { [weak self] in
            guard let self else { return }
            pending = nil
            await model.open(id)
        }
    }
}
