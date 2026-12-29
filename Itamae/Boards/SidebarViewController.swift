import AppKit
import ItamaeCore
import Observation

/// 分類の行。押せることが分かるように、マウスを重ねると薄い背景を出す
final class CategoryRowView: NSTableRowView {
    private(set) var isHovered = false { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                                       owner: self))
        // スクロールで行がマウスの下から外れても、出たことは知らされない
        if isHovered, let window { isHovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) }
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard isHovered, !isSelected else { return }
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 10, dy: 0), xRadius: 5, yRadius: 5).fill()
    }
}

/// 選んでいる行を `Return` か `Space` で開閉できる表
private final class SidebarOutlineView: NSOutlineView {
    var toggle: (Int) -> Bool = { _ in false }

    // `>` のクリックも行のクリックとして受ける。開閉する経路が2つあると、重なって元へ戻る
    override func hitTest(_ point: NSPoint) -> NSView? {
        let view = super.hitTest(point)
        return view?.identifier == NSOutlineView.disclosureButtonIdentifier ? self : view
    }

    override func keyDown(with event: NSEvent) {
        if [36, 49, 76].contains(event.keyCode), event.modifierFlags.isDisjoint(with: [.command, .option, .control]),
           toggle(selectedRow) { return }
        super.keyDown(with: event)
    }
}

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate,
    NSSearchFieldDelegate {
    private final class Node: NSObject {
        let id, title: String
        let item: SidebarItem?
        let children: [Node]
        let isSection: Bool
        var isCategory: Bool { !isSection && !children.isEmpty }

        init(_ id: String, _ title: String, item: SidebarItem? = nil, children: [Node] = [], isSection: Bool = false) {
            self.id = id
            self.title = title
            self.item = item
            self.children = children
            self.isSection = isSection
        }
    }

    private struct State: Equatable, Sendable {
        let favorites: [Board]
        let categories: [BoardCategory]
        let selection: SidebarItem?
    }

    private static let expandedKey = "expandedCategories"

    private let model: AppModel
    private let defaults: UserDefaults
    let outline: NSOutlineView = SidebarOutlineView()
    let delay = SelectionDelay()
    let field = NSSearchField()
    /// 絞り込む言葉（そろえた形）。空なら絞っていない
    private var words: [String] = []
    private var originBeforeSearch: NSPoint?
    private var roots: [Node] = []
    private var shown: State?
    /// 同じ板はお気に入りと板一覧の両方に並ぶので、どちらの行を選んだかを覚える
    private var selectedID: String?
    /// キーで選んで、まだ開いていない行
    private var pending: SidebarItem?
    /// 選んでいる分類の行。板の選択とは別に覚え、表を作り直しても戻す
    private var category: (id: String, selection: SidebarItem?)?
    private var isSyncing = false

    init(model: AppModel, defaults: UserDefaults) {
        self.model = model
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func loadView() {
        let column = NSTableColumn()
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.style = .sourceList
        outline.floatsGroupRows = false
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel("板")
        outline.target = self
        outline.action = #selector(rowClicked)
        (outline as? SidebarOutlineView)?.toggle = { [weak self] in self?.toggle(row: $0) ?? false }
        outline.menu = NSMenu()
        outline.menu?.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = outline
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        field.placeholderString = "板を検索"
        field.setAccessibilityLabel("板を検索")
        field.sendsSearchStringImmediately = true
        field.target = self
        field.action = #selector(search)
        field.delegate = self
        // 欄の元の幅で、サイドバーが広がらないようにする
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view = NSView()
        for part in [field, scroll] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        NSLayoutConstraint.activate([
            // 信号ボタンとツールバーの下に置く
            field.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 6),
            field.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            field.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: field.bottomAnchor, constant: 6),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, model] in
            for await state in Observations({
                State(favorites: model.favorites, categories: model.categories, selection: model.selection)
            }) {
                guard let self else { return }
                render(state)
            }
        }
    }

    private func render(_ state: State) {
        isSyncing = true
        defer { isSyncing = false }
        if state.favorites != shown?.favorites || state.categories != shown?.categories {
            reload(state, at: outline.enclosingScrollView?.contentView.bounds.origin)
        }
        // 別の所で板が選び直されたら、分類の選択はやめる
        if let category, !isSameRow(category.selection, state.selection) { self.category = nil }
        shown = state
        restoreSelection()
    }

    private func reload(_ state: State, at origin: NSPoint?) {
        roots = Self.nodes(state, words)
        outline.reloadData()
        let expanded = Set(defaults.stringArray(forKey: Self.expandedKey) ?? [])
        for section in roots {
            outline.expandItem(section)
            // 絞っている間は、一致した板が見えるようにすべて開く
            for child in section.children where !words.isEmpty || expanded.contains(child.id) { outline.expandItem(child) }
        }
        // 作り直すと先頭へ戻るので、指定の位置へ動かす
        if let clip = outline.enclosingScrollView?.contentView, let origin {
            clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin)
            outline.enclosingScrollView?.reflectScrolledClipView(clip)
        }
    }

    private func restoreSelection() {
        if let row = (0..<outline.numberOfRows).first(where: { (outline.item(atRow: $0) as? Node)?.id == category?.id }) {
            outline.selectRowIndexes([row], byExtendingSelection: false)
        } else {
            select(pending ?? model.selection)
        }
    }

    private func select(_ item: SidebarItem?) {
        let rows = (0..<outline.numberOfRows).filter { matches(outline.item(atRow: $0) as? Node, item) }
        if let row = rows.first(where: { (outline.item(atRow: $0) as? Node)?.id == selectedID }) ?? rows.first {
            outline.selectRowIndexes([row], byExtendingSelection: false)
            selectedID = (outline.item(atRow: row) as? Node)?.id
        } else {
            outline.deselectAll(nil)
        }
    }

    private func matches(_ node: Node?, _ item: SidebarItem?) -> Bool {
        node?.item != nil && isSameRow(node?.item, item)
    }

    // サーバー名が変わっても同じ行とみなす
    private func isSameRow(_ a: SidebarItem?, _ b: SidebarItem?) -> Bool {
        switch (a, b) {
        case (nil, nil), (.saved, .saved): true
        case (.board(let a), .board(let b)): a.directory == b.directory
        default: false
        }
    }

    // MARK: - 検索

    /// 英字の大小、全角と半角、ひらがなとカタカナをそろえる
    private static func fold(_ text: String) -> String {
        let narrow = text.precomposedStringWithCompatibilityMapping
        return (narrow.applyingTransform(.hiraganaToKatakana, reverse: false) ?? narrow).lowercased()
    }

    static func words(_ text: String) -> [String] {
        fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func board(_ board: Board, contains words: [String]) -> Bool {
        let name = fold(board.name), directory = fold(board.directory)
        return words.allSatisfy { name.contains($0) || directory.contains($0) }
    }

    @objc private func search() {
        let new = Self.words(field.stringValue)
        guard new != words else { return }
        if words.isEmpty { originBeforeSearch = outline.enclosingScrollView?.contentView.bounds.origin }
        words = new
        guard let shown else { return }
        isSyncing = true
        defer { isSyncing = false }
        reload(shown, at: new.isEmpty ? originBeforeSearch : .zero)
        restoreSelection()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // 変換中のキーは、変換に使う
        guard !textView.hasMarkedText() else { return false }
        search()
        let first = (0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? Node)?.item != nil }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            if !words.isEmpty, let first { open(row: first) }
        case #selector(NSResponder.moveDown(_:)):
            view.window?.makeFirstResponder(outline)
            if outline.selectedRow < 0, let first { outline.selectRowIndexes([first], byExtendingSelection: false) }
        case #selector(NSResponder.cancelOperation(_:)) where !field.stringValue.isEmpty:
            field.stringValue = ""
            search()
        default: return false
        }
        return true
    }

    private func open(row: Int) {
        guard let node = outline.item(atRow: row) as? Node, let item = node.item else { return }
        isSyncing = true
        outline.selectRowIndexes([row], byExtendingSelection: false)
        outline.scrollRowToVisible(row)
        isSyncing = false
        category = nil
        selectedID = node.id
        pending = nil
        delay.cancel()
        Task.immediate { await model.select(item) }
    }

    // MARK: - 分類の開閉

    @objc private func rowClicked() {
        _ = toggle(row: outline.clickedRow)
    }

    private func toggle(row: Int) -> Bool {
        guard row >= 0, let node = outline.item(atRow: row) as? Node, node.isCategory else { return false }
        if outline.isItemExpanded(node) { outline.collapseItem(node) } else { outline.expandItem(node) }
        return true
    }

    private static func nodes(_ state: State, _ words: [String]) -> [Node] {
        func matching(_ boards: [Board]) -> [Board] { boards.filter { board($0, contains: words) } }
        let favorites = matching(state.favorites).map { Node("favorite/\($0.directory)", $0.name, item: .board($0)) }
        let categories = state.categories.compactMap { category -> Node? in
            let boards = matching(category.boards)
            if !words.isEmpty, boards.isEmpty { return nil }
            return Node("category/\(category.name)", category.name, children: boards.map {
                Node("board/\(category.name)/\($0.directory)", $0.name, item: .board($0))
            })
        }
        if !words.isEmpty {
            let found = [Node("favorites", "お気に入り", children: favorites, isSection: true),
                         Node("menu", "板一覧", children: categories, isSection: true)].filter { !$0.children.isEmpty }
            return found.isEmpty ? [Node("empty", "見つかりませんでした")] : found
        }
        return [
            Node("favorites", "お気に入り",
                 children: favorites.isEmpty ? [Node("hint", "板を右クリックして\n追加できます")] : favorites, isSection: true),
            Node("saved", "保存済み", children: [Node("saved/threads", "読んだスレ", item: .saved)], isSection: true),
            Node("menu", "板一覧", children: categories, isSection: true),
        ]
    }

    // MARK: - 表

    private func children(_ item: Any?) -> [Node] { (item as? Node)?.children ?? roots }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { children(item).count }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { children(item)[index] }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { !children(item).isEmpty }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as? Node)?.isSection == true }

    func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        (item as? Node)?.isSection != true
    }

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        (item as? Node)?.isSection != true
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? Node).map { $0.item != nil || $0.isCategory } ?? false
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        (item as? Node)?.isCategory == true ? CategoryRowView() : nil
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        (item as? Node)?.id == "hint" ? 36 : 24
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? Node else { return nil }
        let isHint = node.id == "hint" || node.id == "empty"
        let text = isHint ? NSTextField(wrappingLabelWithString: node.title) : NSTextField(labelWithString: node.title)
        text.isSelectable = false
        if isHint {
            text.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            text.textColor = .secondaryLabelColor
        } else {
            text.lineBreakMode = .byTruncatingTail
        }
        let cell = NSTableCellView()
        cell.addSubview(text)
        cell.textField = text
        text.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        return cell
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncing, let node = outline.item(atRow: outline.selectedRow) as? Node else { return }
        category = node.isCategory ? (node.id, model.selection) : nil
        guard let item = node.item else {
            // 通り過ぎた板は開かない
            pending = nil
            delay.cancel()
            return
        }
        selectedID = node.id
        pending = item
        delay.run { [weak self] in
            guard let self else { return }
            pending = nil
            await model.select(item)
        }
    }

    func outlineViewItemDidExpand(_ notification: Notification) { remember(notification, expanded: true) }

    func outlineViewItemDidCollapse(_ notification: Notification) { remember(notification, expanded: false) }

    private func remember(_ notification: Notification, expanded: Bool) {
        guard let node = notification.userInfo?["NSObject"] as? Node, !node.isSection else { return }
        // 絞っている間の開閉は覚えない
        if words.isEmpty {
            var ids = Set(defaults.stringArray(forKey: Self.expandedKey) ?? [])
            if expanded { ids.insert(node.id) } else { ids.remove(node.id) }
            defaults.set(ids.sorted(), forKey: Self.expandedKey)
        }
        // 閉じていた分類を開いたら、選んでいる板の行を選び直す
        if expanded, !isSyncing {
            isSyncing = true
            restoreSelection()
            isSyncing = false
        }
    }

    // MARK: - 右クリック

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, row: outline.clickedRow) }

    func fill(_ menu: NSMenu, row: Int) {
        menu.removeAllItems()
        guard row >= 0, case .board(let board) = (outline.item(atRow: row) as? Node)?.item else { return }
        let isFavorite = model.favorites.contains { $0.directory == board.directory }
        let item = menu.addItem(withTitle: isFavorite ? "お気に入りから外す" : "お気に入りに追加",
                                action: #selector(toggleClicked(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = board
    }

    @objc private func toggleClicked(_ sender: NSMenuItem) {
        if let board = sender.representedObject as? Board { model.toggleFavorite(board) }
    }
}
