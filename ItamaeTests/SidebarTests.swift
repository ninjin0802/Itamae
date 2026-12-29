import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private let first = Board(name: "board0", host: "egg.5ch.io", directory: "b0")

private actor MenuTransport: HTTPTransport {
    private(set) var requests: [String] = []
    private var host = "egg.5ch.io"

    func move(to host: String) { self.host = host }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        requests.append(url)
        func boards(_ range: Range<Int>) -> String {
            range.map { #"{"board_name":"board\#($0)","url":"https://\#(host)/b\#($0)/"}"# }.joined(separator: ",")
        }
        let menu = #"{"menu_list":[{"category_name":"c1","category_content":[\#(boards(0..<3))]},"#
            + #"{"category_name":"c2","category_content":[\#(boards(3..<12))]}]}"#
        let body = url.hasSuffix("bbsmenu.json") ? menu : "1700000001.dat<>t (1)\n"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
        return (Data(body.utf8), response)
    }
}

/// 画面に出さないウインドウに置いたサイドバー。行は 見出し、案内、見出し、読んだスレ、見出し、c1、c2
@MainActor private final class Side {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let defaults: UserDefaults
    let transport = MenuTransport()
    let model: AppModel
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let sidebar: SidebarViewController
    let window: NSWindow
    var outline: NSOutlineView { sidebar.outline }
    var clip: NSClipView { outline.enclosingScrollView!.contentView }

    init(height: CGFloat = 600) {
        defaults = UserDefaults(suiteName: suite)!
        weak var this: Side?
        model = AppModel(directory: folder, transport: transport, preferences: Preferences(defaults: defaults),
                         version: "0.1.0", now: { this?.now ?? Date() })
        sidebar = SidebarViewController(model: model, defaults: defaults)
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 220, height: height), styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = sidebar
        window.setContentSize(NSSize(width: 220, height: height))
        // 表は一度も並べていないウインドウのクリックを受けないので、画面の外に置いて後ろに並べる
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderBack(nil)
        sidebar.view.layoutSubtreeIfNeeded()
        this = self
        window.makeFirstResponder(sidebar.outline)
    }

    func start() async throws {
        await model.start()
        try await wait { self.outline.numberOfRows == 7 }
    }

    var expanded: [String] { defaults.stringArray(forKey: "expandedCategories") ?? [] }

    func title(_ row: Int) -> String {
        (outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)?.textField?.stringValue ?? ""
    }

    var selectedTitle: String { outline.selectedRow < 0 ? "" : title(outline.selectedRow) }

    /// 行の右側の余白か、指定した場所を1回押す
    func click(row: Int, at point: NSPoint? = nil, count: Int = 1) throws {
        outline.layoutSubtreeIfNeeded()
        let rect = outline.rect(ofRow: row)
        let location = outline.convert(point ?? NSPoint(x: rect.maxX - 20, y: rect.midY), to: nil)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                            clickCount: count, pressure: 1))
        }
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        // 前面でないウインドウは sendEvent で配られないので、当たったビューに渡す
        let view = try #require(window.contentView?.superview?.hitTest(location))
        view.mouseDown(with: try event(.leftMouseDown))
    }

    func press(_ code: UInt16, _ characters: String) throws {
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        outline.keyDown(with: event)
    }

    func up() throws { try press(126, String(UnicodeScalar(NSUpArrowFunctionKey)!)) }
    func down() throws { try press(125, String(UnicodeScalar(NSDownArrowFunctionKey)!)) }
    func left() throws { try press(123, String(UnicodeScalar(NSLeftArrowFunctionKey)!)) }
    func right() throws { try press(124, String(UnicodeScalar(NSRightArrowFunctionKey)!)) }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    func clean() {
        window.contentViewController = nil
        model.flush()
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor struct SidebarTests {
    @Test(.timeLimit(.minutes(1))) func 分類の行はどこを押しても開閉し記号でも二重にならない() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        try s.click(row: 5)
        #expect(s.outline.numberOfRows == 10 && s.expanded == ["category/c1"])
        try s.click(row: 5, at: NSPoint(x: s.outline.frameOfCell(atColumn: 0, row: 5).minX + 4,
                                        y: s.outline.rect(ofRow: 5).midY))
        #expect(s.outline.numberOfRows == 7 && s.expanded.isEmpty)

        let triangle = s.outline.frameOfOutlineCell(atRow: 5)
        #expect(!triangle.isEmpty)
        try s.click(row: 5, at: NSPoint(x: triangle.midX, y: triangle.midY))
        #expect(s.outline.numberOfRows == 10 && s.expanded == ["category/c1"])
        try s.click(row: 5, at: NSPoint(x: triangle.midX, y: triangle.midY))
        #expect(s.outline.numberOfRows == 7 && s.expanded.isEmpty)

        // 素早く2回押しても、表示と記憶がそろっている
        try s.click(row: 5)
        try s.click(row: 5, count: 2)
        #expect(s.outline.numberOfRows == 7 && s.expanded.isEmpty)

        // 見出しは開閉しない
        try s.click(row: 4)
        #expect(s.outline.numberOfRows == 7)
        #expect(await s.transport.requests.count == 1)
        #expect(s.model.selection == nil)
    }

    @Test func キーで分類に止まり開閉できて通信しない() async throws {
        let s = Side(); defer { s.clean() }
        s.sidebar.delay.isKeyEvent = { true }
        try await s.start()
        s.outline.selectRowIndexes([3], byExtendingSelection: false)
        try await s.wait { s.model.selection == .saved }
        // 見出しは飛ばす
        try s.down()
        #expect(s.selectedTitle == "c1")
        try s.right()
        #expect(s.outline.numberOfRows == 10 && s.expanded == ["category/c1"])
        try s.down()
        #expect(s.selectedTitle == "board0")
        try s.left()
        #expect(s.selectedTitle == "c1")
        try s.left()
        #expect(s.outline.numberOfRows == 7 && s.expanded.isEmpty)
        for (code, key) in [(UInt16(36), "\r"), (49, " ")] {
            try s.press(code, key)
            #expect(s.outline.numberOfRows == 10)
            try s.press(code, key)
            #expect(s.outline.numberOfRows == 7)
        }
        try s.down()
        #expect(s.selectedTitle == "c2")
        try s.up()
        try s.up()
        #expect(s.selectedTitle == "読んだスレ")
        // 通り過ぎた板は開かない
        try s.right()
        try s.down()
        try s.right()
        try s.down()
        try s.down()
        try s.down()
        try s.down()
        #expect(s.selectedTitle == "c2")
        try await Task.sleep(for: .milliseconds(500))
        #expect(s.model.selection == .saved && s.model.thread == nil)
        #expect(await s.transport.requests == ["https://menu.5ch.io/bbsmenu.json"])
    }

    @Test func 分類を選んでいる間に一覧が変わっても選択は残る() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        try s.click(row: 5)
        s.outline.selectRowIndexes([6], byExtendingSelection: false)
        try await s.wait { s.model.selection == .board(first) }
        try s.click(row: 9)
        #expect(s.selectedTitle == "c2")

        s.model.toggleFavorite(first)
        try await s.wait { s.title(1) == "board0" }
        #expect(s.selectedTitle == "c2")
        // 板のサーバーが変わって板一覧が作り直されても残る
        await s.transport.move(to: "new.5ch.io")
        await s.model.start()
        try await s.wait { s.model.selection != .board(first) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.selectedTitle == "c2")

        // 分類を開いても、選択は分類のまま
        s.outline.expandItem(s.outline.item(atRow: s.outline.selectedRow))
        #expect(s.selectedTitle == "c2")
    }

    @Test(.timeLimit(.minutes(1))) func 開閉してもスクロール位置を保つ() async throws {
        let s = Side(height: 150); defer { s.clean() }
        try await s.start()
        s.outline.scrollRowToVisible(6)
        let y = s.clip.bounds.minY
        #expect(y > 0)
        try s.click(row: 6)
        #expect(s.outline.numberOfRows == 16 && s.clip.bounds.minY == y)
        try s.click(row: 6)
        #expect(s.outline.numberOfRows == 7 && s.clip.bounds.minY == y)
    }

    @Test func 分類は読み上げで開閉が分かり重ねると背景が出る() async throws {
        let s = Side(); defer { s.clean() }
        try await s.start()
        let row = try #require(s.outline.rowView(atRow: 5, makeIfNecessary: true) as? CategoryRowView)
        #expect(s.title(5) == "c1")
        // VoiceOver が読むのは表が出す行の要素で、古い形の属性で開閉を返す
        func disclosed() throws -> Bool {
            let rows = try #require(s.outline.value(forKey: "accessibilityRows") as? NSArray)
            let element = try #require(rows[5] as? NSObject)
            let name = NSSelectorFromString("accessibilityAttributeValue:")
            try #require(element.responds(to: name))
            return element.perform(name, with: "AXDisclosing")?.takeUnretainedValue() as? Bool ?? false
        }
        #expect(try !disclosed())
        s.outline.expandItem(s.outline.item(atRow: 5))
        #expect(try disclosed())
        #expect(s.outline.rowView(atRow: 6, makeIfNecessary: true) is CategoryRowView == false)

        let event = try #require(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber,
            context: nil, eventNumber: 0, trackingNumber: 0, userData: nil))
        row.mouseEntered(with: event)
        #expect(row.isHovered)
        row.mouseExited(with: event)
        #expect(!row.isHovered)
    }
}
