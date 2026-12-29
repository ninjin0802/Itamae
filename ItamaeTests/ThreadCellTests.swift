import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private let a = ThreadID(board: "soft", key: "1700000001")!
private let b = ThreadID(board: "soft", key: "1700000002")!
private let board = Board(name: "board", host: "egg.5ch.io", directory: "soft")

private actor ListTransport: HTTPTransport {
    private var list = ""
    private(set) var requests: [String] = []

    func set(_ lines: [(ThreadID, String, Int)]) {
        list = lines.map { "\($0.0.key).dat<>\($0.1) (\($0.2))\n" }.joined()
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        requests.append(url)
        let menu = #"{"menu_list":[{"category_name":"c","category_content":[{"board_name":"board","url":"https://egg.5ch.io/soft/"}]}]}"#
        let body = url.hasSuffix("bbsmenu.json") ? menu : url.hasSuffix("subject.txt") ? list : "name<><>date<>body<>title\n"
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: [:])!
        return (Data(body.utf8), response)
    }
}

/// 選択の待ちを実時間にせず、テストから終わらせる
@MainActor private final class Gate {
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var count: Int { waiting.count }
    func wait() async { await withCheckedContinuation { waiting.append($0) } }
    func open() {
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

@MainActor struct ThreadCellTests {
    @Test func 行の文字列と読み上げ() {
        let row = ThreadRow(id: a, title: "タイトル", count: 13, momentum: 86, unread: 3)
        #expect(row.detail == "13レス　勢い 86")
        #expect(row.badge == "+3")
        #expect(row.spoken == "タイトル、13レス、新着3件")

        let cell = ThreadCellView()
        cell.show(row, compact: false)
        #expect(cell.accessibilityLabel() == "タイトル、13レス、新着3件")
        #expect(cell.title.maximumNumberOfLines == 2)
        #expect(cell.badge.stringValue == "+3")

        cell.show(ThreadRow(id: a, title: "タイトル", count: 13, momentum: 86, unread: 0), compact: true)
        #expect(cell.accessibilityLabel() == "タイトル、13レス")
        #expect(cell.title.maximumNumberOfLines == 1)
        #expect(cell.badge.stringValue.isEmpty)
    }

    @Test func 一覧が更新されて行が動いても選んだスレを保ち開き直さない() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.threadSort = .number
        let transport = ListTransport()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                             now: { now })
        defer {
            model.flush()
            try? FileManager.default.removeItem(at: folder)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let list = ThreadListViewController(model: model, preferences: preferences)
        list.loadViewIfNeeded()
        try await wait { list.placeholder.stringValue == "左の一覧から板を選んでください" }

        let c = ThreadID(board: a.board, key: "1700000003")!, d = ThreadID(board: a.board, key: "1700000004")!
        await transport.set([(a, "A", 1), (b, "B", 1), (c, "C", 1), (d, "D", 1)])
        await model.select(.board(board))
        try await wait { list.rows.map(\.id) == [a, b, c, d] }
        #expect(list.placeholder.isHidden)
        list.view.frame = NSRect(x: 0, y: 0, width: 310, height: 60)
        list.view.layoutSubtreeIfNeeded()
        let clip = try #require(list.table.enclosingScrollView?.contentView)
        clip.scroll(to: NSPoint(x: 0, y: 20))

        // 利用者の操作で選ぶと開く
        list.table.selectRowIndexes([1], byExtendingSelection: false)
        try await wait { model.thread?.title == "title" }

        let gap = list.table.rect(ofRow: 0).minY - clip.bounds.origin.y
        await transport.set([(b, "B", 2), (a, "A", 1), (c, "C", 1), (d, "D", 1)])
        now += 11
        await model.select(.board(board))
        try await wait { list.rows.map(\.id) == [b, a, c, d] }
        #expect(list.table.selectedRow == 0)
        // 上端に見えていた A が同じ所に残る
        #expect(abs(list.table.rect(ofRow: 1).minY - clip.bounds.origin.y - gap) < 1)
        #expect(await transport.requests.filter { $0.hasSuffix(".dat") }.count == 1)
    }

    @Test func お気に入りと板一覧の同じ板は選んだほうの行を保つ() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(["category/c"], forKey: "expandedCategories")
        let model = AppModel(directory: folder, transport: ListTransport(), preferences: Preferences(defaults: defaults),
                             version: "0.1.0", now: { Date() })
        defer {
            model.flush()
            try? FileManager.default.removeItem(at: folder)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let sidebar = SidebarViewController(model: model, defaults: defaults)
        sidebar.loadViewIfNeeded()
        await model.start()
        // 見出し3つ、案内、読んだスレ、分類、板
        try await wait { sidebar.outline.numberOfRows == 7 }

        let menu = NSMenu()
        sidebar.fill(menu, row: 6)
        #expect(menu.items.map(\.title) == ["お気に入りに追加"])
        sidebar.outline.selectRowIndexes([6], byExtendingSelection: false)
        try await wait { model.selection == .board(board) }
        model.toggleFavorite(board)
        // 案内の行がお気に入りの行に入れ替わり、選択は板一覧の行に残る
        try await wait {
            sidebar.fill(menu, row: 1)
            return menu.items.map(\.title) == ["お気に入りから外す"]
        }
        #expect(sidebar.outline.selectedRow == 6)

        sidebar.outline.selectRowIndexes([1], byExtendingSelection: false)
        await model.select(.saved)
        await model.select(.board(board))
        try await wait { sidebar.outline.selectedRow == 1 }
    }

    @Test func お気に入りを変えてもサイドバーのスクロール位置を保つ() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(["category/c"], forKey: "expandedCategories")
        let model = AppModel(directory: folder, transport: ListTransport(), preferences: Preferences(defaults: defaults),
                             version: "0.1.0", now: { Date() })
        defer {
            model.flush()
            try? FileManager.default.removeItem(at: folder)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let sidebar = SidebarViewController(model: model, defaults: defaults)
        sidebar.loadViewIfNeeded()
        sidebar.view.frame = NSRect(x: 0, y: 0, width: 190, height: 80)
        await model.start()
        try await wait { sidebar.outline.numberOfRows == 7 }
        sidebar.view.layoutSubtreeIfNeeded()
        let clip = try #require(sidebar.outline.enclosingScrollView?.contentView)
        clip.scroll(to: NSPoint(x: 0, y: 60))
        let y = clip.bounds.minY
        #expect(y > 0)

        for rows in [7, 7] {
            model.toggleFavorite(board)
            let wanted = model.favorites.isEmpty ? "お気に入りに追加" : "お気に入りから外す"
            try await wait {
                let menu = NSMenu()
                sidebar.fill(menu, row: 6)
                return sidebar.outline.numberOfRows == rows && (model.favorites.isEmpty || !menu.items.isEmpty)
            }
            try await Task.sleep(for: .milliseconds(50))
            #expect(clip.bounds.minY == y, "\(wanted)")
        }
    }

    @Test func キーで選んでいる間は開かず止まってから最後の行だけを開く() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        preferences.threadSort = .number
        let transport = ListTransport()
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        let model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                             now: { now })
        defer {
            model.flush()
            try? FileManager.default.removeItem(at: folder)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let c = ThreadID(board: "soft", key: "1700000003")!
        let list = ThreadListViewController(model: model, preferences: preferences)
        list.loadViewIfNeeded()
        list.delay.isKeyEvent = { true }
        let gate = Gate()
        list.delay.wait = { await gate.wait() }
        await transport.set([(a, "A", 1), (b, "B", 1), (c, "C", 1)])
        await model.select(.board(board))
        try await wait { list.rows.count == 3 }

        list.table.selectRowIndexes([0], byExtendingSelection: false)
        list.table.selectRowIndexes([1], byExtendingSelection: false)
        // 待っている間に一覧が更新されても、選びかけの行に付いていく
        await transport.set([(c, "C", 1), (a, "A", 1), (b, "B", 1)])
        now += 11
        await model.select(.board(board))
        try await wait { list.rows.map(\.id) == [c, a, b] }
        #expect(list.table.selectedRow == 2)
        #expect(await transport.requests.filter { $0.hasSuffix(".dat") }.isEmpty)
        try await wait { gate.count == 2 }
        gate.open()
        try await wait { model.thread?.id == b && model.thread?.title == "title" }
        #expect(await transport.requests.filter { $0.hasSuffix(".dat") } == ["https://egg.5ch.io/soft/dat/\(b.key).dat"])

        // クリックはすぐ開く
        list.delay.isKeyEvent = { false }
        list.table.selectRowIndexes([0], byExtendingSelection: false)
        #expect(model.thread?.id == c)
    }

    @Test func 板もキーで選んでいる間は開かない() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(["category/c"], forKey: "expandedCategories")
        let model = AppModel(directory: folder, transport: ListTransport(), preferences: Preferences(defaults: defaults),
                             version: "0.1.0", now: { Date() })
        defer {
            model.flush()
            try? FileManager.default.removeItem(at: folder)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let sidebar = SidebarViewController(model: model, defaults: defaults)
        sidebar.loadViewIfNeeded()
        sidebar.delay.isKeyEvent = { true }
        let gate = Gate()
        sidebar.delay.wait = { await gate.wait() }
        await model.start()
        try await wait { sidebar.outline.numberOfRows == 7 }
        let hint = sidebar.outline.view(atColumn: 0, row: 1, makeIfNecessary: true) as? NSTableCellView
        #expect(hint?.textField?.stringValue == "板を右クリックして\n追加できます")

        sidebar.outline.selectRowIndexes([6], byExtendingSelection: false)
        #expect(model.selection == nil)
        // 待っている間に表を作り直しても、選びかけの行は戻らない
        model.toggleFavorite(board)
        try await wait {
            let menu = NSMenu()
            sidebar.fill(menu, row: 1)
            return !menu.items.isEmpty
        }
        #expect(sidebar.outline.selectedRow == 6 && model.selection == nil)
        try await wait { gate.count == 1 }
        gate.open()
        try await wait { model.selection == .board(board) }
    }

    private func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(condition())
    }

    @Test func 印は行の文と読み上げの両方に出る() {
        let row = ThreadRow(id: a, title: "タイトル", count: 13, momentum: 86, unread: 0, mark: "過去ログ")
        #expect(row.detail == "過去ログ　13レス　勢い 86")
        #expect(row.spoken == "タイトル、過去ログ、13レス")
    }
}
