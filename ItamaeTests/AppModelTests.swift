import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private struct Reply: Sendable {
    var status = 200
    var body = Data()
}

/// 用意していない URL はオフライン扱いにする。`hold` した URL は `release` まで返さない
private actor FakeTransport: HTTPTransport {
    private var routes: [String: Reply] = [:]
    private var held: Set<String> = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]
    private(set) var requests: [String] = []

    func set(_ url: String, _ body: String, status: Int = 200) { routes[url] = Reply(status: status, body: Data(body.utf8)) }
    func remove(_ url: String) { routes[url] = nil }
    func hold(_ url: String) { held.insert(url) }
    func release(_ url: String) {
        held.remove(url)
        waiting.removeValue(forKey: url)?.resume()
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        requests.append(url)
        if held.contains(url) { await withCheckedContinuation { waiting[url] = $0 } }
        guard let reply = routes[url] else { throw URLError(.notConnectedToInternet) }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: [:])!
        return (reply.body, response)
    }

    func waitFor(_ url: String) async {
        while waiting[url] == nil { await Task.yield() }
    }
}

private final class Clock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

private let board = Board(name: "board", host: "egg.5ch.io", directory: "soft")
private let other = Board(name: "other", host: "egg.5ch.io", directory: "mac")
private let a = ThreadID(board: "soft", key: "1700000001")!
private let b = ThreadID(board: "soft", key: "1700000002")!
private let menuURL = "https://menu.5ch.io/bbsmenu.json"
private let listURL = "https://egg.5ch.io/soft/subject.txt"
private let otherListURL = "https://egg.5ch.io/mac/subject.txt"
private func datURL(_ id: ThreadID) -> String { "https://egg.5ch.io/\(id.board)/dat/\(id.key).dat" }

private func menu(_ name: String) -> String {
    #"{"menu_list":[{"category_name":"c","category_content":[{"board_name":"\#(name)","url":"https://egg.5ch.io/soft/"}]}]}"#
}

private func subject(_ lines: (ThreadID, String, Int)...) -> String {
    lines.map { "\($0.0.key).dat<>\($0.1) (\($0.2))\n" }.joined()
}

private func dat(_ title: String, _ count: Int) -> String {
    (1...count).map { "name<><>date ID:x<>body\($0)<>\($0 == 1 ? title : "")\n" }.joined()
}

@MainActor private final class Fixture {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let transport = FakeTransport()
    let clock = Clock()
    lazy var preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
    private var models: [AppModel] = []

    func model() -> AppModel {
        let model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                             now: { [clock] in clock.now })
        models.append(model)
        return model
    }

    func file(_ path: String) -> String? {
        try? String(contentsOf: folder.appending(path: path), encoding: .utf8)
    }

    func write(_ path: String, _ text: String) throws {
        let file = folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func state() throws -> AppState { try StateStore(directory: folder).load() }

    // 予約した保存が後からフォルダを作り直さないよう、先に書き切る
    func clean() {
        models.forEach { $0.flush() }
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }
}

@MainActor struct AppModelTests {
    @Test func 過去ログの印は残り後の取得に成功すると外れる() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), "消えた", status: 404)
        let first = f.model()
        #expect(!first.isGone(a))
        await first.open(a, host: "egg.5ch.io")
        #expect(first.isGone(a) && first.thread?.isGone == true && first.mark(a) == "過去ログ")
        first.flush()

        await f.transport.remove(datURL(a))
        let model = f.model()
        await model.open(a, host: "egg.5ch.io")
        #expect(model.isGone(a) && model.thread?.isGone == true)

        await f.transport.set(datURL(a), dat("題", 2))
        f.clock.now += 3600
        await model.refresh()
        #expect(!model.isGone(a) && model.thread?.isGone == false && model.mark(a) == nil)
        model.flush()
        #expect(try f.state().gone.isEmpty)
    }

    @Test func 取り直した一覧にないスレは一覧にありませんと出す() async throws {
        let f = Fixture(); defer { f.clean() }
        // 一覧を取った後に立ったスレは、なくて当たり前
        let later = ThreadID(board: "soft", key: "1900000000")!
        await f.transport.set(listURL, subject((a, "題", 1)))
        let model = f.model()
        #expect(model.mark(b) == nil)
        await model.select(.board(board))
        #expect(model.mark(b) == "一覧にありません")
        #expect(model.mark(a) == nil && model.mark(later) == nil && !model.isGone(b))
    }

    @Test func テストで起動した本体は画面もデータも作らない() {
        let delegate = NSApp.delegate as? AppDelegate
        #expect(delegate != nil)
        #expect(delegate?.model == nil)
    }

    @Test func 板一覧は保存済みを先に出して通信の結果に変える() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("cache/bbsmenu.json", menu("old"))
        await f.transport.set(menuURL, menu("new"))
        await f.transport.hold(menuURL)
        let model = f.model()
        let task = Task { await model.start() }
        await f.transport.waitFor(menuURL)
        #expect(model.categories.first?.boards.first?.name == "old")
        #expect(model.isLoading)
        await f.transport.release(menuURL)
        await task.value
        #expect(model.categories.first?.boards.first?.name == "new")
        #expect(!model.isLoading && model.notice == nil)
        #expect(f.file("cache/bbsmenu.json") == menu("new"))

        await f.transport.remove(menuURL)
        let offline = f.model()
        await offline.start()
        #expect(offline.categories.first?.boards.first?.name == "new")
        #expect(offline.notice == "インターネットに接続できません")
    }

    @Test func スレ一覧は保存済みを先に出して通信の結果に変える() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("cache/soft/subject.txt", subject((a, "old", 1)))
        await f.transport.set(listURL, subject((a, "new", 2)))
        await f.transport.hold(listURL)
        let model = f.model()
        let task = Task { await model.select(.board(board)) }
        await f.transport.waitFor(listURL)
        #expect(model.threads.map(\.title) == ["old"])
        #expect(model.isLoading)
        await f.transport.release(listURL)
        await task.value
        #expect(model.selection == .board(board))
        #expect(model.threads.map(\.title) == ["new"])
        #expect(f.file("cache/soft/subject.txt") == subject((a, "new", 2)))

        await f.transport.set(listURL, "", status: 503)
        f.clock.now += 11
        await model.refresh()
        #expect(model.threads.map(\.title) == ["new"])
        #expect(model.notice == "読み込めませんでした（503）")
    }

    @Test func 並べ替えと絞り込みを反映する() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(listURL, subject((a, "apple", 1), (b, "banana", 5)))
        let model = f.model()
        await model.select(.board(board))
        f.preferences.threadSort = .count
        #expect(model.threads.map(\.id) == [b, a])
        f.preferences.threadAscending = true
        #expect(model.threads.map(\.id) == [a, b])
        model.filter = "app"
        #expect(model.threads.map(\.id) == [a])
    }

    @Test func datは保存済みを先に出して通信の結果に変える() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("logs/soft/\(a.key).dat", dat("title", 1))
        await f.transport.set(datURL(a), dat("title", 3))
        await f.transport.hold(datURL(a))
        let model = f.model()
        let task = Task { await model.open(a, host: board.host) }
        await f.transport.waitFor(datURL(a))
        #expect(model.thread?.posts.count == 1)
        #expect(model.thread?.title == "title")
        #expect(model.isLoading)
        await f.transport.release(datURL(a))
        await task.value
        #expect(model.thread?.posts.count == 3)
        #expect(f.file("logs/soft/\(a.key).dat") == dat("title", 3))
        model.flush()
        let record = try #require(try f.state().threads[a.storageKey])
        #expect(record.count == 3 && record.title == "title" && record.host == board.host)

        await f.transport.remove(datURL(a))
        f.clock.now += 11
        await model.refresh()
        #expect(model.thread?.posts.count == 3)
        #expect(model.notice == "インターネットに接続できません")
    }

    @Test func 遅れて届いた前のスレの応答は画面に出さずログは残す() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 2))
        await f.transport.set(datURL(b), dat("B", 1))
        await f.transport.hold(datURL(a))
        let model = f.model()
        let task = Task { await model.open(a, host: board.host) }
        await f.transport.waitFor(datURL(a))
        await model.open(b, host: board.host)
        #expect(!model.isLoading)
        await f.transport.release(datURL(a))
        await task.value
        #expect(model.thread?.id == b && model.thread?.title == "B")
        #expect(f.file("logs/soft/\(a.key).dat") == dat("A", 2))
        model.flush()
        #expect(try f.state().threads[a.storageKey]?.count == 2)
    }

    @Test func 読み込み中のスレを開き直すと二重に取らず結果を出す() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 2))
        await f.transport.hold(datURL(a))
        let model = f.model()
        let task = Task { await model.open(a, host: board.host) }
        await f.transport.waitFor(datURL(a))
        await model.open(a, host: board.host)
        await f.transport.release(datURL(a))
        await task.value
        #expect(model.thread?.posts.count == 2)
        #expect(await f.transport.requests == [datURL(a)])
    }

    @Test func 遅れて届いた前の板の一覧は出さない() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(listURL, subject((a, "A", 1)))
        await f.transport.hold(listURL)
        let model = f.model()
        let task = Task { await model.select(.board(board)) }
        await f.transport.waitFor(listURL)
        await model.select(.board(other))
        await f.transport.release(listURL)
        await task.value
        #expect(model.threads.isEmpty)
        #expect(f.file("cache/soft/subject.txt") == subject((a, "A", 1)))
    }

    @Test func 十秒以内は通信せず手動の更新だけ知らせる() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(listURL, subject((a, "A", 1)))
        await f.transport.set(datURL(a), dat("A", 1))
        f.preferences.refreshInterval = 10
        let model = f.model()
        await model.select(.board(board))
        await model.select(.board(board))
        #expect(model.notice == nil)
        f.clock.now += 4
        await model.refresh()
        #expect(model.notice == "あと 6 秒で更新できます")
        await model.open(a, host: board.host)
        #expect(model.notice == nil)
        await model.refresh()
        #expect(model.notice == "あと 10 秒で更新できます")
        #expect(await f.transport.requests == [listURL, datURL(a)])
        f.clock.now += 11
        await model.refresh()
        #expect(await f.transport.requests == [listURL, datURL(a), datURL(a)])
    }

    @Test func サーバーの引っ越しは開いているスレとタブにも反映する() async {
        let f = Fixture(); defer { f.clean() }
        let old = "https://old.5ch.io/soft/dat/\(a.key).dat"
        await f.transport.set(old, dat("A", 1))
        await f.transport.set(datURL(a), dat("A", 2))
        await f.transport.set(menuURL, menu("board"))
        let model = f.model()
        await model.open(a, host: "old.5ch.io")
        await model.start()
        #expect(model.thread?.host == "egg.5ch.io" && model.tab?.host == "egg.5ch.io")
        f.clock.now += 11
        await model.refresh()
        #expect(await f.transport.requests.last == datURL(a))
    }

    @Test func 同じスレを開き直すと新しいサーバーになる() async {
        let f = Fixture(); defer { f.clean() }
        let model = f.model()
        await model.open(a, host: "old.5ch.io")
        await model.open(a, host: "egg.5ch.io")
        #expect(model.thread?.host == "egg.5ch.io" && model.tab?.host == "egg.5ch.io")
    }

    @Test func 失敗した板へ間隔内に戻ると理由を出す() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(listURL, "", status: 503)
        let model = f.model()
        await model.select(.board(board))
        await model.select(.board(other))
        await model.select(.board(board))
        #expect(model.notice == "読み込めませんでした（503）" && model.canRetry)
        #expect(await f.transport.requests.count { $0 == listURL } == 1)
    }

    @Test func 過去ログになったら内容を残して知らせる() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 2))
        let model = f.model()
        await model.open(a, host: board.host)
        await f.transport.set(datURL(a), "", status: 404)
        f.clock.now += 11
        await model.refresh()
        #expect(model.thread?.posts.count == 2)
        #expect(model.thread?.isGone == true)
        #expect(model.notice == "このスレは過去ログになりました")

        await f.transport.set(datURL(b), "", status: 404)
        await model.open(b, host: board.host)
        #expect(model.thread?.posts.isEmpty == true)
        #expect(model.thread?.isGone == true)
    }

    @Test func 開いた直後は既読の次が最初の新着() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 3))
        await f.transport.set(datURL(b), dat("B", 1))
        let model = f.model()
        await model.open(a, host: board.host)
        #expect(model.thread?.firstUnread == 1)
        model.markRead(upTo: 2)
        await model.open(b, host: board.host)
        await model.open(a, host: board.host)
        #expect(model.thread?.firstUnread == 3)
        model.markRead(upTo: 3)
        await model.open(b, host: board.host)
        await model.open(a, host: board.host)
        #expect(model.thread?.firstUnread == nil)
        #expect(model.unread(ThreadSummary(id: a, title: "A", count: 5)) == 2)

        await f.transport.set(datURL(a), dat("A", 5))
        f.clock.now += 11
        await model.refresh()
        #expect(model.thread?.firstUnread == 4)
    }

    @Test func 保存済みは開いた順でログのあるスレを出す() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 1))
        await f.transport.set(datURL(b), dat("B", 2))
        let model = f.model()
        await model.open(a, host: board.host)
        f.clock.now += 1
        await model.open(b, host: board.host)
        await model.select(.saved)
        #expect(model.threads.map(\.title) == ["B", "A"])
        #expect(model.threads.map(\.count) == [2, 1])
        // 読んだスレは向きの設定を受けない
        f.preferences.threadAscending = true
        #expect(model.threads.map(\.title) == ["B", "A"])

        try FileManager.default.removeItem(at: f.folder.appending(path: "logs/soft/\(b.key).dat"))
        await model.select(.saved)
        #expect(model.threads.map(\.title) == ["A"])
    }

    @Test func 新しい版のデータは知らせて書かない() async throws {
        let f = Fixture(); defer { f.clean() }
        let json = #"{"schemaVersion":99}"#
        try f.write("state.json", json)
        await f.transport.set(datURL(a), dat("A", 1))
        let model = f.model()
        await model.start()
        #expect(model.notice == "新しい版のアプリで作られたデータです（形式 99）")
        model.toggleFavorite(board)
        await model.open(a, host: board.host)
        model.flush()
        #expect(model.favorites == [board])
        #expect(f.file("state.json") == json)
        #expect(f.file("logs/soft/\(a.key).dat") == dat("A", 1))
    }

    @Test func 壊れたデータは控えの名前を知らせて空で始める() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("state.json", "{broken")
        let model = f.model()
        let backup = try #require(try FileManager.default.contentsOfDirectory(atPath: f.folder.path).first)
        await model.start()
        #expect(model.notice == "保存データが壊れていたため、\(backup) に移しました")
        #expect(model.favorites.isEmpty)
        model.toggleFavorite(board)
        model.flush()
        #expect(try f.state().favorites == [board])
    }

    @Test func ログを消してもお気に入りと既読と下書きは残る() async throws {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(datURL(a), dat("A", 2))
        let model = f.model()
        model.toggleFavorite(board)
        await model.open(a, host: board.host)
        model.markRead(upTo: 2)
        model.setDraft(Draft(name: "", mail: "sage", message: "text"), for: a)
        await model.select(.saved)
        #expect(model.logBytes() == dat("A", 2).utf8.count)
        try model.removeLogs()
        model.flush()
        #expect(model.logBytes() == 0 && model.threads.isEmpty)
        let state = try f.state()
        #expect(state.favorites == [board])
        #expect(state.threads[a.storageKey]?.readUpTo == 2)
        #expect(f.model().draft(for: a).message == "text")
    }

    @Test func 保存は1回にまとめて後で行いflushは直ちに書く() async throws {
        let f = Fixture(); defer { f.clean() }
        let model = f.model()
        model.toggleFavorite(board)
        let scheduled = try #require(model.saveTask)
        model.toggleFavorite(other)
        #expect(model.saveTask == scheduled)
        #expect(f.file("state.json") == nil)
        model.flush()
        #expect(model.saveTask == nil)
        #expect(try f.state().favorites == [board, other])

        model.saveDelay = .zero
        model.toggleFavorite(other)
        await model.saveTask?.value
        #expect(try f.state().favorites == [board])
    }

    @Test func 保存に失敗しても状態は保つ() throws {
        let f = Fixture(); defer { f.clean() }
        let model = f.model()
        // フォルダの場所にファイルを置くと保存できない
        try Data().write(to: f.folder)
        model.toggleFavorite(board)
        model.flush()
        #expect(model.notice?.hasPrefix("保存できませんでした（") == true)
        #expect(model.favorites == [board])
    }

    @Test func 読めなかったデータは上書きしない() throws {
        let f = Fixture(); defer { f.clean() }
        // state.json がフォルダだと読み込みに失敗する
        try f.write("state.json/keep", "x")
        let model = f.model()
        #expect(model.notice?.hasPrefix("保存データを読めませんでした（") == true)
        model.toggleFavorite(board)
        model.flush()
        #expect(f.file("state.json/keep") == "x")
    }

    @Test func 設定は残り戻すと初期値になる() {
        let f = Fixture(); defer { f.clean() }
        let defaults = UserDefaults(suiteName: f.suite)!
        defaults.set("keep", forKey: "unrelated")
        let preferences = f.preferences
        #expect(preferences.fontSize == 15 && preferences.threadSort == .momentum)
        preferences.appearance = .dark
        preferences.fontName = "Menlo"
        preferences.fontSize = 99
        preferences.lineSpacing = .wide
        preferences.accent = "red"
        preferences.compactRows = true
        preferences.threadSort = .number
        #expect(!preferences.threadAscending)
        preferences.threadAscending = true
        #expect(preferences.fontSize == 30)

        let reopened = Preferences(defaults: defaults)
        #expect(reopened.appearance == .dark && reopened.fontName == "Menlo" && reopened.fontSize == 30)
        #expect(reopened.lineSpacing == .wide && reopened.accent == "red" && reopened.compactRows)
        #expect(reopened.threadSort == .number && reopened.threadAscending)

        reopened.fontSize = 1
        #expect(reopened.fontSize == 10)
        reopened.reset()
        for preferences in [reopened, Preferences(defaults: defaults)] {
            #expect(preferences.appearance == .auto && preferences.fontName == nil && preferences.fontSize == 15)
            #expect(preferences.lineSpacing == .standard && preferences.accent == nil && !preferences.compactRows)
            #expect(preferences.threadSort == .momentum && !preferences.threadAscending)
        }
        #expect(defaults.string(forKey: "unrelated") == "keep")
    }

    @Test func 異常な応答では保存済みのログを上書きしない() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("logs/soft/\(a.key).dat", dat("title", 2))
        await f.transport.set(datURL(a), "<html>error</html>")
        let model = f.model()
        await model.open(a, host: board.host)
        #expect(model.thread?.posts.count == 2)
        #expect(model.notice == "読み込めませんでした（5ch の応答が正しくありません）")
        #expect(f.file("logs/soft/\(a.key).dat") == dat("title", 2))
    }

    @Test func スレが1件もない一覧は失敗にしてキャッシュも画面も変えない() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("cache/soft/subject.txt", subject((a, "old", 1)))
        for body in ["", "<html>error</html>"] {
            await f.transport.set(listURL, body)
            let model = f.model()
            await model.select(.board(board))
            #expect(model.threads.map(\.title) == ["old"])
            #expect(model.notice == "読み込めませんでした（5ch の応答が正しくありません）")
            #expect(f.file("cache/soft/subject.txt") == subject((a, "old", 1)))
        }
    }

    @Test func 板が1件もない板一覧は失敗にしてキャッシュも画面も変えない() async throws {
        let f = Fixture(); defer { f.clean() }
        try f.write("cache/bbsmenu.json", menu("old"))
        await f.transport.set(menuURL, #"{"menu_list":[]}"#)
        let model = f.model()
        await model.start()
        #expect(model.categories.first?.boards.first?.name == "old")
        #expect(model.notice == "読み込めませんでした（5ch の応答が正しくありません）")
        #expect(f.file("cache/bbsmenu.json") == menu("old"))
    }

    @Test func 板一覧を取ったらお気に入りと選択中の板のサーバー名を合わせる() async throws {
        let f = Fixture(); defer { f.clean() }
        let old = Board(name: "board", host: "old.5ch.io", directory: "soft")
        try StateStore(directory: f.folder).save(AppState(favorites: [old, other]))
        await f.transport.set(menuURL, menu("board"))
        await f.transport.hold(menuURL)
        let model = f.model()
        let task = Task { await model.start() }
        await f.transport.waitFor(menuURL)
        await model.select(.board(old))
        await f.transport.release(menuURL)
        await task.value
        #expect(model.favorites == [board, other])
        #expect(model.selection == .board(board))
        model.flush()
        #expect(try f.state().favorites == [board, other])

        // 変わらなければ保存しない
        await model.start()
        #expect(model.saveTask == nil)
    }

    @Test func 保存済みのスレは板一覧のサーバー名で開く() async throws {
        let f = Fixture(); defer { f.clean() }
        let record = ThreadRecord(title: "A", host: "old.5ch.io", lastModified: nil, count: 1, readUpTo: 0,
                                  openedAt: f.clock.now)
        try StateStore(directory: f.folder).save(AppState(threads: [a.storageKey: record]))
        try f.write("logs/soft/\(a.key).dat", dat("A", 1))
        await f.transport.set(menuURL, menu("board"))
        await f.transport.set(datURL(a), dat("A", 2))
        let model = f.model()
        await model.start()
        await model.select(.saved)
        await model.open(a)
        #expect(await f.transport.requests == [menuURL, datURL(a)])
        #expect(model.thread?.posts.count == 2)
    }

    @Test func 本文のスレへのリンクは板一覧のサーバー名で開きなければリンクのまま() async {
        let f = Fixture(); defer { f.clean() }
        await f.transport.set(menuURL, menu("board"))
        await f.transport.set(datURL(a), dat("A", 1))
        let model = f.model()
        await model.start()
        await model.open(ThreadLink(host: "old.5ch.io", id: a))
        #expect(model.thread?.host == "egg.5ch.io")
        let unknown = ThreadID(board: "none", key: "1700000001")!
        await model.open(ThreadLink(host: "old.5ch.io", id: unknown))
        #expect(await f.transport.requests.last == "https://old.5ch.io/none/dat/1700000001.dat")
    }

    @Test func 知らせは閉じられ通信の失敗だけ再読み込みできる() async {
        let f = Fixture(); defer { f.clean() }
        let model = f.model()
        await model.select(.board(board))
        #expect(model.canRetry)
        model.dismissNotice()
        #expect(model.notice == nil && !model.canRetry)

        f.clock.now += 3600
        await model.refresh()
        // スレを開いていても、失敗した一覧を取り直す
        await f.transport.set(datURL(a), dat("A", 1))
        await model.open(a, host: board.host)
        #expect(!model.canRetry)
        f.clock.now += 3600
        await model.select(.board(board))
        await f.transport.set(listURL, subject((a, "A", 1)))
        f.clock.now += 3600
        await model.retry()
        #expect(model.threads.map(\.title) == ["A"])
        #expect(model.notice == nil && !model.canRetry)
    }

}
