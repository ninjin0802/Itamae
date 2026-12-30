import AppKit
import ItamaeCore
import Observation

/// `⌘` クリックと右クリックは、選択を変えずに行を新しいタブで開く
final class ThreadTable: NSTableView {
    var openInNewTab: (Int) -> Void = { _ in }
    var menuForRow: (Int) -> NSMenu? = { _ in nil }

    private func row(of event: NSEvent) -> Int { row(at: convert(event.locationInWindow, from: nil)) }

    override func mouseDown(with event: NSEvent) {
        let row = row(of: event)
        guard event.modifierFlags.contains(.command), row >= 0 else { return super.mouseDown(with: event) }
        openInNewTab(row)
    }

    override func menu(for event: NSEvent) -> NSMenu? { menuForRow(row(of: event)) }
}

final class ThreadListViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private struct State: Sendable {
        let selection: SidebarItem?
        let rows: [ThreadRow]
        let openID: ThreadID?
        let compact, isLoading, isFiltering: Bool
        let accent: String?
        /// 並び順と絞り込み。変わったときは、見ていた行を追わない
        let order: String
    }

    private let model: AppModel
    private let preferences: Preferences
    let table = ThreadTable()
    let delay = SelectionDelay()
    let placeholder = NSTextField(wrappingLabelWithString: "")
    private(set) var rows: [ThreadRow] = []
    var isBoardsHidden = false { didSet { if selection == nil { placeholder.stringValue = guide } } }
    private var guide: String {
        isBoardsHidden ? "板一覧を表示して\(preferences.hint(.toggleBoards))、板を選んでください" : "左の一覧から板を選んでください"
    }
    private var compact = false
    private var accent: String?
    private var order = ""
    /// 取り直しの後に保っている行と、そのときに合わせた位置
    private var held: (id: ThreadID, gap: CGFloat, y: CGFloat)?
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
        table.openInNewTab = { [weak self] in self?.openInNewTab(row: $0) }
        table.menuForRow = { [weak self] in self?.menu(row: $0) }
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
        table.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(tableResized),
                                               name: NSView.frameDidChangeNotification, object: table)
        Task { [weak self, model, preferences] in
            for await state in Observations({
                State(selection: model.selection,
                      rows: model.threads.map {
                          ThreadRow(id: $0.id, title: $0.title, count: $0.count, momentum: model.momentum($0),
                                    unread: model.unread($0) ?? 0,
                                    mark: model.selection == .saved ? model.mark($0.id) : nil)
                      },
                      openID: model.thread?.id, compact: preferences.compactRows, isLoading: model.isLoading,
                      isFiltering: !model.filter.isEmpty, accent: preferences.accent,
                      order: "\(preferences.threadSort) \(preferences.threadAscending) \(model.filter)")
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
            // 取り直しで行が動いても、上端に見えていたスレを同じ所に置く
            let seen = state.selection == selection && state.order == order ? visibleFromTop() : []
            accent = state.accent
            rows = state.rows
            compact = state.compact
            // 作り直しの途中の大きさの変化では合わせない
            held = nil
            table.reloadData()
            restore(seen)
        }
        order = state.order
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
        placeholder.stringValue = Self.placeholder(state, guide: guide)
        placeholder.isHidden = placeholder.stringValue.isEmpty
    }

    /// 一番上を見ているときは空。そのまま一番上に置く
    private func visibleFromTop() -> [(id: ThreadID, gap: CGFloat)] {
        guard let scroll = table.enclosingScrollView else { return [] }
        let bounds = scroll.contentView.bounds
        let top = bounds.minY + scroll.contentInsets.top
        guard top > 0 else { return [] }
        // 利用者が動かしていなければ、前に保った行を使う。直後の行の高さは仮で、選び直すと違う行になる
        let kept = held.flatMap { abs(bounds.minY - $0.y) < 0.5 ? (id: $0.id, gap: $0.gap) : nil }
        return (kept.map { [$0] } ?? []) + rows.indices.compactMap { row in
            let rect = table.rect(ofRow: row)
            return rect.maxY > top && rect.minY < bounds.maxY ? (rows[row].id, rect.minY - bounds.minY) : nil
        }
    }

    private func restore(_ seen: [(id: ThreadID, gap: CGFloat)]) {
        // 並べ直しで位置が詰められるので、保つ行を覚える前に済ませる
        table.layoutSubtreeIfNeeded()
        held = seen.first { old in rows.contains { $0.id == old.id } }.map { ($0.id, $0.gap, 0) }
        scrollToHeld()
    }

    private func scrollToHeld() {
        guard let scroll = table.enclosingScrollView, let held, let row = rows.firstIndex(where: { $0.id == held.id })
        else { return }
        var bounds = scroll.contentView.bounds
        bounds.origin.y = table.rect(ofRow: row).minY - held.gap
        let origin = scroll.contentView.constrainBoundsRect(bounds).origin
        self.held?.y = origin.y
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    // 作り直した行の高さは初めは仮の値で、後から変わると見ていた行がずれる。利用者が動かすまでは合わせ直す
    @objc private func tableResized() {
        guard let held, let y = table.enclosingScrollView?.contentView.bounds.minY else { return }
        if abs(y - held.y) < 0.5 { scrollToHeld() } else { self.held = nil }
    }

    private static func placeholder(_ state: State, guide: String) -> String {
        guard let selection = state.selection else { return guide }
        if !state.rows.isEmpty { return "" }
        if state.isFiltering { return "一致するスレはありません" }
        if state.isLoading { return "読み込んでいます…" }
        return selection == .saved ? "保存済みのスレはありません" : "スレがありません"
    }

    func openInNewTab(row: Int) {
        if rows.indices.contains(row) { openInNewTab(rows[row].id) }
    }

    private func openInNewTab(_ id: ThreadID) {
        delay.cancel()
        pending = nil
        Task.immediate { await model.open(id, newTab: true) }
    }

    private func menu(row: Int) -> NSMenu? {
        guard rows.indices.contains(row) else { return nil }
        let menu = NSMenu()
        let item = menu.addItem(withTitle: "新しいタブで開く", action: #selector(openFromMenu(_:)), keyEquivalent: "")
        item.target = self
        // メニューを出している間に行が並び替わっても、同じスレを開く
        item.representedObject = rows[row].id
        return menu
    }

    @objc private func openFromMenu(_ item: NSMenuItem) {
        if let id = item.representedObject as? ThreadID { openInNewTab(id) }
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
