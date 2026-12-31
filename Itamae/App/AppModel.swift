import Foundation
import ItamaeCore
import Observation

/// 画面の状態と操作。遅れて届いた応答は、今も選ばれている板やスレの分だけを画面に出す
@MainActor @Observable final class AppModel {
    /// 送ったもの。`after` は送る直前の最後の番号（読めていなければ 0）
    struct Sent {
        let draft: Draft
        var after: Int
        let host, title: String
    }

    /// 番号が分からず、送信後の取得で探す自分のレス
    struct Search: Equatable {
        let id = UUID()
        let after: Int
        let message: String
        /// スレ立ては >>1 だけを調べる
        var firstOnly = false
    }

    /// 立てようとしたスレ。`before` は送る前の一覧、`at` は送った時刻
    struct Creation {
        let draft: ThreadDraft
        let board: Board
        let before: Set<ThreadID>
        var at: Date
    }

    /// 書き込めなかった（確認画面、失敗、不明）送信
    enum Unsent: Equatable { case post(ThreadID, host: String), thread }

    enum Request: Hashable, Sendable {
        case menu
        case list(String)
        case thread(ThreadID)
    }

    var categories: [BoardCategory] = []
    var selection: SidebarItem? {
        didSet {
            if case .board(let old) = oldValue, Self.directory(selection) != old.directory,
               stopped[.list(old.directory)] != nil {
                stopped[.list(old.directory)] = nil
            }
        }
    }
    var thread: OpenThread? {
        didSet {
            if let id = oldValue?.id, id != thread?.id, stopped[.thread(id)] != nil { stopped[.thread(id)] = nil }
        }
    }
    static let tabLimit = 20
    var tabs: [ThreadTab] = []
    var tabIndex = 0
    var tab: ThreadTab? { tabs.indices.contains(tabIndex) ? tabs[tabIndex] : nil }
    /// 空のタブを出す前に見ていたタブ。空のタブは保存しないので、代わりにこれを選んでいたことにする
    @ObservationIgnored var beforeEmpty: UUID?
    /// キーは `ThreadTab.key`。画面の状態なので、観測も保存もしない
    @ObservationIgnored var positions: [UUID: ReadingPosition] = [:]
    /// 出している知らせ。ほかに知らせがなければ、自動更新が止まっていることを出す
    var notice: String? {
        get { message ?? stoppedNotice }
        set { message = newValue }
    }
    var message: String?
    /// 最後に出した残り秒数の知らせ
    @ObservationIgnored var waitNotice: String?
    /// 自動更新が止まっている相手と、それぞれの理由
    var stopped: [Request: String] = [:] { didSet { stoppedWait = "" } }
    /// 再読み込みが間隔待ちで断られたときに、止まっている知らせに添える
    private var stoppedWait = ""
    /// 裏の取得中に頼まれたもの。値は手動の更新かどうか
    @ObservationIgnored var requested: [Request: Bool] = [:]
    var filter = ""
    var failure: (message: String, request: Request)?
    /// 送ったスレごとの状況と、送った内容
    var postings: [ThreadID: PostingState] = [:]
    @ObservationIgnored var sent: [ThreadID: Sent] = [:]
    @ObservationIgnored var searching: [ThreadID: Search] = [:]
    /// スレ立ての状況。キーは板の名前
    var creations: [String: PostingState] = [:]
    /// 今の送信のまとまりで、書き込めなかったもの
    @ObservationIgnored var unsent: Unsent? {
        didSet { if unsent != nil { failures += 1 } }
    }
    /// `unsent` を入れた回数。増えていれば、間に何かが書き込めなかった
    @ObservationIgnored private(set) var failures = 0
    @ObservationIgnored var created: [String: Creation] = [:]
    @ObservationIgnored var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    var state = AppState()
    var listed: [ThreadSummary] = []
    var loading: Set<Request> = []
    /// 裏で取っているもの（自動更新、返信の確認）。画面を描き直さないように、観測させず `loading` にも入れない
    @ObservationIgnored var quiet: Set<Request> = []
    /// 走っている取得の終わりを待つもの
    @ObservationIgnored var waiting: [Request: [CheckedContinuation<Void, Never>]] = [:]
    /// 書き込みかスレ立てに成功した
    @ObservationIgnored var didPost: () -> Void = {}
    /// 自分への返信が新しく届いた
    @ObservationIgnored var didReceiveReplies: (ThreadID, _ host: String, _ title: String, [Post]) -> Void = { _, _, _, _ in }
    /// スレを最後に取りに行った時刻
    @ObservationIgnored var fetchedAt: [ThreadID: Date] = [:]
    /// 直前の取得が失敗したスレと板の理由
    @ObservationIgnored var reasons: [Request: String] = [:]
    /// 開いているスレを取りに行った結果
    @ObservationIgnored var didFetch: (_ added: Bool, _ error: (any Error)?, _ isAuto: Bool) -> Void = { _, _, _ in }
    /// 選んでいる板の一覧を取りに行った結果
    @ObservationIgnored var didFetchList: (_ changed: Bool, _ error: (any Error)?, _ isAuto: Bool) -> Void = { _, _, _ in }

    @ObservationIgnored private(set) var saveTask: Task<Void, Never>?
    @ObservationIgnored var saveDelay = Duration.seconds(1)
    @ObservationIgnored private var unsaved = false
    @ObservationIgnored private var canSave = true
    @ObservationIgnored var isDiscarded = false
    /// この起動で取り直した板のスレ一覧にあった番号
    var boardLists: [String: (at: Date, keys: Set<String>)] = [:]

    private let directory: URL
    let client: FiveChClient
    let poster: Poster
    private let store: StateStore
    let logs: LogStore
    let gate = RefreshGate<Request>()
    let preferences: Preferences
    let now: () -> Date

    init(directory: URL, transport: any HTTPTransport, preferences: Preferences, version: String,
         now: @escaping () -> Date) {
        self.directory = directory
        client = FiveChClient(transport: transport, version: version)
        poster = Poster(transport: transport, version: version)
        store = StateStore(directory: directory)
        logs = LogStore(directory: directory)
        self.preferences = preferences
        self.now = now
        do {
            state = try store.load()
        } catch StateError.corrupted(let backup) {
            notice = StateError.corrupted(backup: backup).localizedDescription
        } catch let error as StateError {
            canSave = false
            notice = error.localizedDescription
        } catch {
            // 読めなかっただけのデータを、空の状態で上書きしない
            canSave = false
            notice = "保存データを読めませんでした（\(error.localizedDescription)）"
        }
        tabs = (state.tabs ?? []).prefix(Self.tabLimit).compactMap { saved in
            Self.threadID(saved.thread).map { ThreadTab(id: $0, host: saved.host, title: saved.title) }
        }
        tabIndex = max(0, min(state.selectedTab ?? 0, tabs.count - 1))
    }

    var favorites: [Board] { state.favorites }

    var ngEntries: [NGEntry] { state.ng }

    func addNG(_ entry: NGEntry) {
        guard !entry.isBlank, !state.ng.contains(entry) else { return }
        state.ng.append(entry)
        changed()
    }

    func removeNG(_ entry: NGEntry) {
        guard state.ng.contains(entry) else { return }
        state.ng.removeAll { $0 == entry }
        changed()
    }

    var threads: [ThreadSummary] {
        // 保存済みは開いた日時の順のまま出す
        ThreadList.arrange(listed, sort: selection == .saved ? .number : preferences.threadSort,
                           ascending: selection != .saved && preferences.threadAscending, filter: filter, now: now())
    }

    var isLoading: Bool {
        if loading.contains(.menu) { return true }
        if case .board(let board) = selection, loading.contains(.list(board.directory)) { return true }
        return isLoadingThread
    }

    var isLoadingThread: Bool { thread.map { isLoading($0.id) } ?? false }

    func isLoading(_ id: ThreadID) -> Bool { loading.contains(.thread(id)) }

    /// 今の知らせが通信の失敗なら、同じものを取り直せる
    var canRetry: Bool { notice != nil && (message == nil || message == failure?.message) }

    func dismissNotice() {
        if message != nil { message = nil } else { stopped = [:] }
    }

    private var stoppedNotice: String? {
        var thread: String?, list: String?
        for (request, reason) in stopped {
            if case .thread = request { thread = reason } else { list = reason }
        }
        func text(_ name: String, _ reason: String) -> String { "\(name)の自動更新を止めました。\(reason)" }
        let body: String
        switch (thread, list) {
        case (nil, nil): return nil
        case (let thread?, nil): body = text("スレ", thread)
        case (nil, let list?): body = text("スレ一覧", list)
        case (let thread?, let list?):
            body = thread == list ? text("スレとスレ一覧", thread) : text("スレ", thread) + "。" + text("スレ一覧", list)
        }
        return stoppedWait.isEmpty ? body : "\(body)（\(stoppedWait)）"
    }

    /// 失敗の知らせの相手と、自動更新が止まっている相手をすべて取り直す
    func retry() async {
        var targets = Set(stopped.keys)
        if message != nil || stopped.isEmpty, let request = failure?.request { targets.insert(request) }
        guard !targets.isEmpty else { return }
        notice = nil
        stoppedWait = ""
        var waits: [TimeInterval] = []
        // 止まっていない相手の失敗。後の相手の残り秒数で上書きされるので控える
        var other: (message: String, request: Request)?
        func keepOther() {
            if let failure, message == failure.message, stopped[failure.request] == nil { other = failure }
        }
        if targets.contains(.menu) {
            await loadMenu()
            keepOther()
        }
        if targets.contains(where: { if case .thread = $0 { true } else { false } }), let thread {
            waits.append(await loadThread(thread.id, host: thread.host, openedAt: now(), manual: true) ?? 0)
            keepOther()
        }
        if targets.contains(where: { if case .list = $0 { true } else { false } }), case .board(let board) = selection {
            waits.append(await loadList(board, manual: true))
            keepOther()
        }
        // 止まったままの相手があれば、残り秒数や失敗の知らせで隠さず、何が止まっているかと再読み込みを出す
        guard !stopped.isEmpty else { return }
        let wait = waits.max() ?? 0
        if wait > 0 { stoppedWait = Self.waitMessage(wait) }
        if let other {
            (failure, message) = (other, other.message)
        } else if waits.contains(where: { $0 > 0 && message == Self.waitMessage($0) })
                    || failure.map({ stopped[$0.request] != nil && message == $0.message }) == true {
            message = nil
        }
    }

    // 起動時の保存データの知らせを消さないよう、ここでは notice を空にしない
    func start() async {
        if let data = cache("bbsmenu.json"), let saved = try? BoardMenuParser.parse(data) { categories = saved }
        await loadMenu()
    }

    func select(_ item: SidebarItem) async {
        selection = item
        notice = nil
        switch item {
        case .saved:
            listed = savedThreads()
        case .board(let board):
            listed = cache("\(board.directory)/subject.txt").map { SubjectParser.parse($0, board: board.directory) } ?? []
            await loadList(board, manual: false)
        }
    }

    /// `list` は、スレを開いていても一覧のほうを更新する
    func refresh(list: Bool = false) async {
        notice = nil
        if let thread, !list {
            await loadThread(thread.id, host: thread.host, openedAt: now(), manual: true)
            return
        }
        switch selection {
        case .board(let board): await loadList(board, manual: true)
        case .saved: listed = savedThreads()
        case nil: await loadMenu()
        }
    }

    /// 開いているスレの続きを取る。間隔が足りなくて取らなければ、残りの秒数を返す
    func autoRefresh() async -> TimeInterval {
        guard let thread else { return 0 }
        return await loadThread(thread.id, host: thread.host, openedAt: now(), manual: false, auto: true) ?? 0
    }

    /// 選んでいる板の一覧を取り直す。間隔が足りなくて取らなければ、残りの秒数を返す
    func autoRefreshList() async -> TimeInterval {
        guard case .board(let board) = selection else { return 0 }
        return await loadList(board, manual: false, auto: true)
    }

    func autoRefreshStopped(_ error: any Error, list: Bool = false) {
        let request: Request
        if list, case .board(let board) = selection {
            request = .list(board.directory)
        } else if !list, let id = thread?.id {
            request = .thread(id)
        } else {
            return
        }
        stopped[request] = Self.message("読み込めませんでした", error)
        // 隠れている知らせを出すために消すのは、この相手の失敗か残り秒数だけ
        if message == waitNotice || (failure?.request == request && message == failure?.message) { message = nil }
    }

    func toggleFavorite(_ board: Board) {
        if let index = state.favorites.firstIndex(where: { $0.directory == board.directory }) {
            state.favorites.remove(at: index)
        } else {
            state.favorites.append(board)
        }
        changed()
    }

    func markRead(upTo number: Int) {
        guard let id = thread?.id else { return }
        let before = state.threads[id.storageKey]?.readUpTo
        state.markRead(id, upTo: number)
        if state.threads[id.storageKey]?.readUpTo != before { changed() }
    }

    /// 開いているスレの既読位置
    var readUpTo: Int { thread.flatMap { state.threads[$0.id.storageKey]?.readUpTo } ?? 0 }

    /// 開いているスレの自分のレスの番号
    var ownPosts: Set<Int> { thread.flatMap { state.threads[$0.id.storageKey]?.mine } ?? [] }

    func unread(_ summary: ThreadSummary) -> Int? { state.unread(summary) }

    func isGone(_ id: ThreadID) -> Bool { state.gone.contains(id.storageKey) }

    /// 題名や一覧に添える印
    func mark(_ id: ThreadID) -> String? {
        if isGone(id) { return "過去ログ" }
        // 一覧を取った後に立ったスレは、なくて当たり前
        guard let list = boardLists[id.board], !list.keys.contains(id.key), id.createdAt < list.at else { return nil }
        return "一覧にありません"
    }

    func momentum(_ summary: ThreadSummary) -> Int { Int(summary.momentum(now: now()).rounded()) }

    // MARK: - 返信の通知

    /// 時計が戻されると先の日時が残るので、今に直して返す
    func lastFetch(_ id: ThreadID) -> Date? {
        if let at = fetchedAt[id], at > now() { fetchedAt[id] = now() }
        return fetchedAt[id]
    }

    /// 返信を調べに行くスレ。自分が書いてから 3 日以内のものを新しい順に 10 個まで
    func replyTargets() -> [(id: ThreadID, host: String)] {
        let since = now().addingTimeInterval(-3 * 86400)
        return state.threads.compactMap { key, record -> (id: ThreadID, host: String, at: Date)? in
            let parts = key.split(separator: "/").map(String.init)
            guard let at = record.postedAt, at >= since, record.mine?.isEmpty == false, record.count < 1000,
                  !state.gone.contains(key), parts.count == 2, let id = ThreadID(board: parts[0], key: parts[1])
            else { return nil }
            return (id, menuBoard(id.board)?.host ?? record.host, at)
        }
        .sorted { $0.at > $1.at }.prefix(10).map { ($0.id, $0.host) }
    }

    /// 続きを取り、返信があれば `didReceiveReplies` で知らせる。失敗は false
    func checkReplies(_ id: ThreadID, host: String) async -> Bool {
        // 開いているスレは自動更新と同じ扱い。裏の確認なので、失敗は自動更新を止める回数に数えない
        await loadThread(id, host: host, openedAt: now(), manual: false, auto: thread?.id == id,
                         countsFailure: false) != nil
    }

    func report(_ posts: [Post], of id: ThreadID, after: Int) {
        guard let record = state.threads[id.storageKey] else { return }
        let replies = Replies.to(record.mine ?? [], in: posts, after: after)
            .filter { record.notified?.contains($0.number) != true }
        guard !replies.isEmpty else { return }
        state.threads[id.storageKey]?.notified = (record.notified ?? []).union(replies.map(\.number))
        changed()
        didReceiveReplies(id, record.host, record.title, replies)
    }

    func logBytes() -> Int { (try? logs.totalBytes()) ?? 0 }

    func removeLogs() throws {
        try logs.removeAll()
        if selection == .saved { listed = [] }
    }

    /// 削除の後に、保存データを作り直さない
    func discard() {
        isDiscarded = true
        canSave = false
        saveTask?.cancel()
        saveTask = nil
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        guard unsaved, canSave else { return }
        do {
            try store.save(state)
            unsaved = false
        } catch {
            saveFailed(error)
        }
    }

    // MARK: - 保存

    func changed() {
        unsaved = true
        guard canSave, saveTask == nil else { return }
        saveTask = Task {
            try? await Task.sleep(for: saveDelay)
            if !Task.isCancelled { flush() }
        }
    }

    func cache(_ path: String) -> Data? {
        try? Data(contentsOf: directory.appending(path: "cache/\(path)"))
    }

    func saveCache(_ data: Data, _ path: String) {
        guard !isDiscarded else { return }
        let file = directory.appending(path: "cache/\(path)")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            saveFailed(error)
        }
    }
}
