import AppKit
import ItamaeCore

/// 全板のスレタイ検索の画面。`Return` を押したときだけ探す
final class TitleSearchSheet: NSWindow, NSSearchFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    let field = NSSearchField()
    let table: NSTableView
    let status = NSTextField(wrappingLabelWithString: "")
    let note = NSTextField(labelWithString: "検索の言葉は、5ch の外のサイト ff5ch.syoboi.jp に送られます。")
    let browserButton = NSButton(title: "ブラウザで開く", target: nil, action: nil)
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var onOpen: (ThreadLink) -> Void = { _ in }
    private(set) var task: Task<Void, Never>?
    private let search: TitleSearch
    private var results: [SearchResult] = []
    private var isSearching = false
    /// ブラウザで開く言葉
    private var failed = ""

    // 画像と同じく 5ch とは別の通信にし、Cookie を持たない
    nonisolated static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        return configuration
    }

    init(search: TitleSearch) {
        self.search = search
        let results = ResultTable()
        table = results
        super.init(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440), styleMask: [.titled, .resizable],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        contentMinSize = NSSize(width: 420, height: 300)

        let title = NSTextField(labelWithString: "全板のスレタイ検索")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        note.font = .systemFont(ofSize: 11)
        note.textColor = .secondaryLabelColor
        note.lineBreakMode = .byTruncatingTail
        field.placeholderString = "スレの題名を検索"
        field.setAccessibilityLabel("スレの題名を検索")
        field.delegate = self

        for (identifier, name, width) in [("title", "題名", 340), ("board", "板", 110), ("count", "レス", 50)] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(identifier))
            column.title = name
            column.width = CGFloat(width)
            column.resizingMask = identifier == "title" ? .autoresizingMask : .userResizingMask
            table.addTableColumn(column)
        }
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.usesAlternatingRowBackgroundColors = true
        table.setAccessibilityLabel("検索結果")
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        results.onReturn = { [weak self] in self?.openSelected() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        status.textColor = .secondaryLabelColor
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.setContentHuggingPriority(.defaultLow, for: .horizontal)
        browserButton.target = self
        browserButton.action = #selector(openBrowser)
        browserButton.isHidden = true
        let close = NSButton(title: "閉じる", target: self, action: #selector(dismiss))
        close.keyEquivalent = "\u{1b}"
        let bottom = NSStackView()
        bottom.setViews([status], in: .leading)
        bottom.setViews([browserButton, close], in: .trailing)

        let stack = NSStackView(views: [title, field, note, scroll, bottom])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        contentView = stack
        for view in [field, scroll, bottom] {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true
        }
        setContentSize(NSSize(width: 560, height: 440))
        initialFirstResponder = field
    }

    private func submit() {
        let word = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        // 送り直すと進行中の分を捨てることになり、10秒の間隔で次も送れない
        guard !word.isEmpty, !isSearching else { return }
        isSearching = true
        status.stringValue = "検索中…"
        browserButton.isHidden = true
        task = Task { [weak self, search] in
            defer { self?.isSearching = false }
            do {
                let found = try await search.search(word, now: Date())
                guard let self else { return }
                results = found
                table.reloadData()
                status.stringValue = found.isEmpty ? "見つかりませんでした" : "\(found.count)件"
                if !found.isEmpty {
                    table.selectRowIndexes([0], byExtendingSelection: false)
                    table.scrollRowToVisible(0)
                    makeFirstResponder(table)
                }
            } catch let error as SearchError {
                guard let self else { return }
                status.stringValue = error.localizedDescription
                // 待てば送れるので、ブラウザは勧めない
                if case .wait = error { return }
                offerBrowser(word)
            } catch {
                guard let self else { return }
                status.stringValue = "検索できませんでした（\(error.localizedDescription)）"
                offerBrowser(word)
            }
        }
    }

    private func offerBrowser(_ word: String) {
        results = []
        table.reloadData()
        failed = word
        browserButton.isHidden = false
    }

    func openSelected() { open(table.selectedRow) }

    @objc private func clicked() { open(table.clickedRow) }

    private func open(_ row: Int) {
        guard results.indices.contains(row) else { return }
        let link = results[row].link
        dismiss()
        onOpen(link)
    }

    @objc private func dismiss() { sheetParent?.endSheet(self) }

    @objc private func openBrowser() { openURL(TitleSearch.page(failed)) }

    // 変換中の Return は、入力の仕組みが先に使う
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        submit()
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let result = results[row]
        let value = switch column?.identifier.rawValue {
        case "title": result.title
        case "board": result.board
        default: result.count.map(String.init) ?? ""
        }
        let label = NSTextField(labelWithString: value)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = value
        return label
    }

    private final class ResultTable: NSTableView {
        var onReturn: () -> Void = {}

        override func keyDown(with event: NSEvent) {
            if [36, 76].contains(event.keyCode) { onReturn() } else { super.keyDown(with: event) }
        }
    }
}
