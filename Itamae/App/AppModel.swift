import Foundation
import ItamaeCore
import Observation

enum SidebarItem: Hashable {
    case saved
    case board(Board)
}

struct OpenThread {
    let id: ThreadID
    var host: String
    var title: String
    var posts: [Post]
    var firstUnread: Int?
    var isGone: Bool
    /// 最後に増えたレスが自動更新で届いた
    var isAutoUpdate = false
}

/// タブ1つ。解析したレスは持たず、見せているタブの中身は `AppModel.thread` にある
struct ThreadTab {
    let key = UUID()
    /// nil は、まだ何も開いていない空のタブ
    var id: ThreadID?
    var host, title: String
    /// 開いたスレの順と、今いる位置。保存しない
    var history: [(id: ThreadID, host: String)]
    var position = 0

    init(id: ThreadID, host: String, title: String = "") {
        self.id = id
        self.host = host
        self.title = title
        history = [(id, host)]
    }

    init() {
        host = ""
        title = "新しいタブ"
        history = []
    }
}

/// 読んでいた位置。画素ではなく、一番上のレスの番号とずれ
typealias ReadingPosition = (number: Int, gap: CGFloat)

enum PostingState: Equatable {
    case idle
    case sending
    case confirm(message: String, form: PostForm)
    case failed(String)
    case unknown
}

/// 画面の状態と操作。遅れて届いた応答は、今も選ばれている板やスレの分だけを画面に出す
@MainActor @Observable final class AppModel {
    /// 送ったもの。`after` は送る直前の最後の番号（読めていなければ 0）
    private struct Sent {
        let draft: Draft
        var after: Int
        let host, title: String
    }

    /// 番号が分からず、送信後の取得で探す自分のレス
    private struct Search: Equatable {
        let id = UUID()
        let after: Int
        let message: String
        /// スレ立ては >>1 だけを調べる
        var firstOnly = false
    }

    /// 立てようとしたスレ。`before` は送る前の一覧、`at` は送った時刻
    private struct Creation {
        let draft: ThreadDraft
        let board: Board
        let before: Set<ThreadID>
        var at: Date
    }

    /// 書き込めなかった（確認画面、失敗、不明）送信
    enum Unsent: Equatable { case post(ThreadID, host: String), thread }

    private enum Request: Hashable, Sendable {
        case menu
        case list(String)
        case thread(ThreadID)
    }

    private(set) var categories: [BoardCategory] = []
    private(set) var selection: SidebarItem? {
        didSet {
            if case .board(let old) = oldValue, Self.directory(selection) != old.directory,
               stopped[.list(old.directory)] != nil {
                stopped[.list(old.directory)] = nil
            }
        }
    }
    private(set) var thread: OpenThread? {
        didSet {
            if let id = oldValue?.id, id != thread?.id, stopped[.thread(id)] != nil { stopped[.thread(id)] = nil }
        }
    }
    static let tabLimit = 20
    private(set) var tabs: [ThreadTab] = []
    private(set) var tabIndex = 0
    var tab: ThreadTab? { tabs.indices.contains(tabIndex) ? tabs[tabIndex] : nil }
    /// 空のタブを出す前に見ていたタブ。空のタブは保存しないので、代わりにこれを選んでいたことにする
    @ObservationIgnored private var beforeEmpty: UUID?
    /// キーは `ThreadTab.key`。画面の状態なので、観測も保存もしない
    @ObservationIgnored private(set) var positions: [UUID: ReadingPosition] = [:]
    /// 出している知らせ。ほかに知らせがなければ、自動更新が止まっていることを出す
    private(set) var notice: String? {
        get { message ?? stoppedNotice }
        set { message = newValue }
    }
    private var message: String?
    /// 最後に出した残り秒数の知らせ
    @ObservationIgnored private var waitNotice: String?
    /// 自動更新が止まっている相手と、それぞれの理由
    private var stopped: [Request: String] = [:] { didSet { stoppedWait = "" } }
    /// 再読み込みが間隔待ちで断られたときに、止まっている知らせに添える
    private var stoppedWait = ""
    /// 裏の取得中に頼まれたもの。値は手動の更新かどうか
    @ObservationIgnored private var requested: [Request: Bool] = [:]
    var filter = ""
    private var failure: (message: String, request: Request)?
    /// 送ったスレごとの状況と、送った内容
    private var postings: [ThreadID: PostingState] = [:]
    @ObservationIgnored private var sent: [ThreadID: Sent] = [:]
    @ObservationIgnored private var searching: [ThreadID: Search] = [:]
    /// スレ立ての状況。キーは板の名前
    private var creations: [String: PostingState] = [:]
    /// 今の送信のまとまりで、書き込めなかったもの
    @ObservationIgnored private(set) var unsent: Unsent?
    @ObservationIgnored private var created: [String: Creation] = [:]
    @ObservationIgnored var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }

    private var state = AppState()
    private var listed: [ThreadSummary] = []
    private var loading: Set<Request> = []
    /// 裏で取っているもの（自動更新、返信の確認）。画面を描き直さないように、観測させず `loading` にも入れない
    @ObservationIgnored private var quiet: Set<Request> = []
    /// 走っている取得の終わりを待つもの
    @ObservationIgnored private var waiting: [Request: [CheckedContinuation<Void, Never>]] = [:]
    /// 書き込みかスレ立てに成功した
    @ObservationIgnored var didPost: () -> Void = {}
    /// 自分への返信が新しく届いた
    @ObservationIgnored var didReceiveReplies: (ThreadID, _ host: String, _ title: String, [Post]) -> Void = { _, _, _, _ in }
    /// スレを最後に取りに行った時刻
    @ObservationIgnored private(set) var fetchedAt: [ThreadID: Date] = [:]
    /// 直前の取得が失敗したスレと板の理由
    @ObservationIgnored private var reasons: [Request: String] = [:]
    /// 開いているスレを取りに行った結果
    @ObservationIgnored var didFetch: (_ added: Bool, _ error: (any Error)?, _ isAuto: Bool) -> Void = { _, _, _ in }
    /// 選んでいる板の一覧を取りに行った結果
    @ObservationIgnored var didFetchList: (_ changed: Bool, _ error: (any Error)?, _ isAuto: Bool) -> Void = { _, _, _ in }

    @ObservationIgnored private(set) var saveTask: Task<Void, Never>?
    @ObservationIgnored var saveDelay = Duration.seconds(1)
    @ObservationIgnored private var unsaved = false
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var isDiscarded = false
    /// この起動で取り直した板のスレ一覧にあった番号
    private var boardLists: [String: (at: Date, keys: Set<String>)] = [:]

    private let directory: URL
    private let client: FiveChClient
    private let poster: Poster
    private let store: StateStore
    private let logs: LogStore
    private let gate = RefreshGate<Request>()
    private let preferences: Preferences
    private let now: () -> Date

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

    /// 一覧の行を開く。サーバー名は選んでいる板か板一覧のものを使い、板一覧になければ開いたときのもの
    func open(_ id: ThreadID, newTab: Bool = false) async {
        let host: String? = if case .board(let board) = selection, board.directory == id.board {
            board.host
        } else {
            menuBoard(id.board)?.host ?? state.threads[id.storageKey]?.host
        }
        guard let host else { return }
        await open(id, host: host, newTab: newTab)
    }

    /// 今のタブか新しいタブで開く。ほかのタブで開いているスレなら、そのタブへ移る
    func open(_ id: ThreadID, host: String, newTab: Bool = false) async {
        notice = nil
        if tab?.id != id, let index = tabs.firstIndex(where: { $0.id == id }) { return await selectTab(index) }
        // 空のタブにいれば、新しいタブで開くときもそこに出す
        if tabs.isEmpty || (newTab && tab?.id != nil && tab?.id != id) {
            guard canAddTab() else { return }
            tabs.append(ThreadTab(id: id, host: host))
            tabIndex = tabs.count - 1
        } else if tabs[tabIndex].id != id {
            // ほかから開いたら、先の履歴は捨てる
            tabs[tabIndex].history = tabs[tabIndex].history.prefix(tabs[tabIndex].position + 1) + [(id, host)]
            tabs[tabIndex].position = tabs[tabIndex].history.count - 1
            replaceThread(id)
        }
        await present(host: host)
    }

    /// 本文のスレへのリンク。板一覧に同じ板があれば、そのサーバー名で開く
    func open(_ link: ThreadLink, newTab: Bool = false) async {
        await open(link.id, host: menuBoard(link.id.board)?.host ?? link.host, newTab: newTab)
    }

    func canGo(_ offset: Int) -> Bool { tab.map { $0.history.indices.contains($0.position + offset) } ?? false }

    /// 今のタブの履歴を戻る（-1）か進む（1）
    func go(_ offset: Int) async {
        guard canGo(offset) else { return }
        notice = nil
        tabs[tabIndex].position += offset
        let entry = tabs[tabIndex].history[tabs[tabIndex].position]
        replaceThread(entry.id)
        await present(host: menuBoard(entry.id.board)?.host ?? entry.host)
    }

    // MARK: - タブ

    /// 起動時に、選んでいたタブだけを開き直す
    func restoreTabs() async {
        guard thread == nil, tab != nil else { return }
        await present()
    }

    /// 空のタブを右端に足して移る。空のタブは1つまで
    func newTab() {
        guard let tab, tab.id != nil, canAddTab() else { return }
        notice = nil
        beforeEmpty = tab.key
        tabs.append(ThreadTab())
        tabIndex = tabs.count - 1
        thread = nil
        saveTabs()
    }

    private func canAddTab() -> Bool {
        if tabs.count < Self.tabLimit { return true }
        notice = "タブは \(Self.tabLimit) 個までです。どれかを閉じてから開いてください"
        return false
    }

    func selectTab(_ index: Int) async {
        // 起動直後は、選んでいるタブでもまだ出していない
        guard tabs.indices.contains(index), index != tabIndex || (thread == nil && tab?.id != nil) else { return }
        let key = tabs[index].key
        // 空のタブは、離れたら消す
        if key != tab?.key, tab?.id == nil { tabs.remove(at: tabIndex) }
        tabIndex = tabs.firstIndex { $0.key == key }!
        notice = nil
        await present()
    }

    /// 次（1）か前（-1）のタブ。端まで行ったら反対の端へ
    func selectAdjacentTab(_ step: Int) async {
        guard tabs.count > 1 else { return }
        await selectTab((tabIndex + step + tabs.count) % tabs.count)
    }

    /// 最後の1つを閉じると、何も開いていない状態になる（⌘W は呼ばずにウインドウを閉じる）
    func closeTab(_ index: Int) async {
        guard tabs.indices.contains(index) else { return }
        let wasShown = index == tabIndex
        positions[tabs.remove(at: index).key] = nil
        if tabs.isEmpty {
            (notice, thread) = (nil, nil)
            return saveTabs()
        }
        if index < tabIndex || tabIndex == tabs.count { tabIndex -= 1 }
        guard wasShown else { return saveTabs() }
        // 右隣があれば右隣、なければ左隣
        notice = nil
        await present()
    }

    func moveTab(from: Int, to: Int) {
        guard tabs.indices.contains(from), tabs.indices.contains(to), from != to else { return }
        let shown = tabs[tabIndex].key
        tabs.insert(tabs.remove(at: from), at: to)
        tabIndex = tabs.firstIndex { $0.key == shown }!
        saveTabs()
    }

    /// 画面がスレを入れ替える前に呼ぶ。タブの中身が変わっていれば覚えない
    func remember(_ position: ReadingPosition, tab key: UUID, thread id: ThreadID) {
        if tabs.contains(where: { $0.key == key && $0.id == id }) { positions[key] = position }
    }

    private func replaceThread(_ id: ThreadID) {
        positions[tabs[tabIndex].key] = nil
        tabs[tabIndex].id = id
        tabs[tabIndex].title = ""
    }

    /// 選んでいるタブのスレを出し、保存したログから読み直して続きを取る
    private func present(host: String? = nil) async {
        guard let tab else { return }
        guard let id = tab.id else {
            thread = nil
            return saveTabs()
        }
        let host = host ?? menuBoard(id.board)?.host ?? tab.host
        let openedAt = now()
        tabs[tabIndex].host = host
        let record = state.threads[id.storageKey]
        if let title = record?.title, !title.isEmpty { tabs[tabIndex].title = title }
        if thread?.id != id {
            thread = OpenThread(id: id, host: host, title: record?.title ?? tab.title, posts: [], firstUnread: nil,
                                isGone: isGone(id))
            saveTabs()
            if record != nil {
                state.threads[id.storageKey]?.openedAt = openedAt
                state.threads[id.storageKey]?.host = host
                changed()
            }
            if let data = try? logs.data(for: id) {
                let log = await Self.parse(data)
                // 解析の間に別のスレを選んだか、通信の結果が先に出ていれば捨てる
                if thread?.id == id, thread?.posts.isEmpty == true {
                    remember(id, host: host, log: log, lastModified: state.threads[id.storageKey]?.lastModified,
                             openedAt: openedAt)
                    show(log)
                }
            }
        } else {
            if thread?.host != host { thread?.host = host }
            saveTabs()
        }
        await loadThread(id, host: host, openedAt: openedAt, manual: false)
    }

    private func saveTabs() {
        let kept = tabs.filter { $0.id != nil }
        let saved = kept.compactMap { tab in tab.id.map { SavedTab(thread: $0.storageKey, host: tab.host, title: tab.title) } }
        let key = tab?.id == nil ? beforeEmpty : tab?.key
        let selected = kept.isEmpty ? nil : kept.firstIndex { $0.key == key } ?? kept.count - 1
        guard state.tabs != saved || state.selectedTab != selected else { return }
        state.tabs = saved
        state.selectedTab = selected
        changed()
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

    private func report(_ posts: [Post], of id: ThreadID, after: Int) {
        guard let record = state.threads[id.storageKey] else { return }
        let replies = Replies.to(record.mine ?? [], in: posts, after: after)
            .filter { record.notified?.contains($0.number) != true }
        guard !replies.isEmpty else { return }
        state.threads[id.storageKey]?.notified = (record.notified ?? []).union(replies.map(\.number))
        changed()
        didReceiveReplies(id, record.host, record.title, replies)
    }

    func draft(for id: ThreadID) -> Draft {
        state.drafts[id.storageKey] ?? Draft(name: "", mail: "", message: "")
    }

    func setDraft(_ draft: Draft, for id: ThreadID) {
        let value = draft == Draft(name: "", mail: "", message: "") ? nil : draft
        guard state.drafts[id.storageKey] != value else { return }
        state.drafts[id.storageKey] = value
        changed()
    }

    // MARK: - 書き込み

    var posting: PostingState { thread.flatMap { postings[$0.id] } ?? .idle }

    /// どれかの書き込みかスレ立ての返事を待っている
    var isSending: Bool { postings.values.contains(.sending) || creations.values.contains(.sending) }

    func submitDraft() async {
        guard let thread, !thread.isGone else { return }
        let id = thread.id
        switch posting {
        case .sending, .confirm: return
        case .idle, .failed, .unknown: break
        }
        let draft = draft(for: id)
        guard !draft.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        // 送っている間に終了しても、下書きが残るようにする
        flush()
        beginSending()
        postings[id] = .sending
        sent[id] = Sent(draft: draft, after: lastNumber(thread), host: thread.host, title: thread.title)
        do {
            let outcome = try await poster.submit(draft, host: thread.host, id: id)
            await finish(outcome, id)
        } catch {
            unsent = .post(id, host: thread.host)
            postings[id] = .failed(Self.message("書き込めませんでした", error))
        }
    }

    func confirmPost() async {
        guard let thread, case .confirm(_, let form) = posting else { return }
        let id = thread.id
        beginSending()
        postings[id] = .sending
        // 確認を読んでいる間に届いたレスは、自分のものではない
        sent[id]?.after = lastNumber(thread)
        await finish(await poster.confirm(form, id: id), id)
    }

    func cancelPost() {
        guard let id = thread?.id, case .confirm = posting else { return }
        postings[id] = nil
    }

    private func beginSending() {
        if !isSending { unsent = nil }
    }

    private func finish(_ outcome: PostOutcome, _ id: ThreadID) async {
        if case .success = outcome {} else if let host = sent[id]?.host { unsent = .post(id, host: host) }
        switch outcome {
        case .confirm(let message, let form): postings[id] = .confirm(message: message, form: form)
        case .failure(let message): postings[id] = .failed(message)
        case .unknown: postings[id] = .unknown
        case .success(let number, _):
            postings[id] = nil
            didPost()
            if let number, let sent = sent[id], number > sent.after {
                searching[id] = nil
                markPosted(number, id)
            } else {
                // 送る前の番号が分からなければ、前からある他人の同じ本文と区別できないので探さない
                searching[id] = sent[id].flatMap { $0.after > 0 ? Search(after: $0.after, message: $0.draft.message) : nil }
            }
            var draft = draft(for: id)
            // 送っている間に書き足した本文は消さない
            if draft.message == sent[id]?.draft.message {
                draft.message = ""
                setDraft(draft, for: id)
            }
            flush()
            await reload(afterPostingTo: id)
        }
    }

    // MARK: - スレ立て

    func threadDraft(for board: Board) -> ThreadDraft {
        state.threadDrafts[board.directory] ?? ThreadDraft(subject: "", name: "", mail: "", message: "")
    }

    func setThreadDraft(_ draft: ThreadDraft, for board: Board) {
        let value = draft == ThreadDraft(subject: "", name: "", mail: "", message: "") ? nil : draft
        guard state.threadDrafts[board.directory] != value else { return }
        state.threadDrafts[board.directory] = value
        changed()
    }

    func creation(for board: Board) -> PostingState { creations[board.directory] ?? .idle }

    func createThread(on board: Board) async {
        let key = board.directory
        switch creation(for: board) {
        case .sending, .confirm: return
        case .idle, .failed, .unknown: break
        }
        let draft = threadDraft(for: board)
        guard ![draft.subject, draft.message].contains(where: { $0.allSatisfy(\.isWhitespace) }) else { return }
        flush()
        let target = Board(name: board.name, host: menuBoard(key)?.host ?? board.host, directory: key)
        created[key] = Creation(draft: draft, board: target, before: Set(cachedThreads(key).map(\.id)), at: now())
        beginSending()
        creations[key] = .sending
        do {
            await finishCreation(try await poster.create(draft, board: target), key)
        } catch {
            unsent = .thread
            creations[key] = .failed(Self.message("スレを立てられませんでした", error))
        }
    }

    func confirmThread(on board: Board) async {
        let key = board.directory
        guard case .confirm(_, let form) = creation(for: board), let target = created[key]?.board else { return }
        beginSending()
        creations[key] = .sending
        // 確認を読んでいる間に立った同じ題名のスレは、自分のものではない
        created[key]?.at = now()
        await finishCreation(await poster.confirmCreation(form, board: target), key)
    }

    func cancelThread(on board: Board) {
        guard case .confirm = creation(for: board) else { return }
        creations[board.directory] = nil
    }

    private func finishCreation(_ outcome: PostOutcome, _ key: String) async {
        if case .success = outcome {} else { unsent = .thread }
        switch outcome {
        case .confirm(let message, let form): creations[key] = .confirm(message: message, form: form)
        case .failure(let message): creations[key] = .failed(message)
        case .unknown: creations[key] = .unknown
        case .success(_, let place):
            creations[key] = nil
            didPost()
            guard let creation = created[key] else { return }
            let board = creation.board
            var draft = threadDraft(for: board)
            // 送っている間に書き換えた下書きは消さない
            if draft.subject == creation.draft.subject, draft.message == creation.draft.message {
                draft.subject = ""
                draft.message = ""
                setThreadDraft(draft, for: board)
            }
            flush()
            var id = place
            if id == nil { id = await findCreated(creation) }
            if let id {
                sent[id] = Sent(draft: Draft(name: creation.draft.name, mail: creation.draft.mail,
                                             message: creation.draft.message),
                                after: 0, host: board.host, title: creation.draft.subject)
                searching[id] = Search(after: 0, message: creation.draft.message, firstOnly: true)
            }
            // 送った後に別の板へ移っていたら、勝手に画面を変えない
            let isSelected = if case .board(let current) = selection { current.directory == key } else { false }
            if let id, isSelected {
                await open(id, host: board.host)
            } else {
                notice = (isSelected ? "" : "\(board.name)に") + "スレを立てました。一覧から開いてください"
            }
        }
    }

    /// 一覧を1回だけ更新して、立てたスレを探す。1つに決まらなければ nil
    private func findCreated(_ creation: Creation) async -> ThreadID? {
        let board = creation.board
        // 送る前から走っている自動更新には立てたスレが入らないことがあるので、終わるのを待つ
        while loading.contains(.list(board.directory)) || quiet.contains(.list(board.directory)) {
            await withCheckedContinuation { waiting[.list(board.directory), default: []].append($0) }
        }
        let wait = await gate.waitTime(for: .list(board.directory), now: now())
        if wait > 0 { await sleep(.seconds(wait + 0.1)) }
        await loadList(board, manual: false)
        // shortcut: 時計のずれは 30 秒まで。それより進んでいる Mac では見つからず、一覧から開いてもらう
        let earliest = creation.at.addingTimeInterval(-30)
        let found = cachedThreads(board.directory).filter {
            !creation.before.contains($0.id) && $0.id.createdAt >= earliest
                && PostBody.isSameTitle(creation.draft.subject, $0.title)
        }
        return found.count == 1 ? found[0].id : nil
    }

    private func cachedThreads(_ directory: String) -> [ThreadSummary] {
        cache("\(directory)/subject.txt").map { SubjectParser.parse($0, board: directory) } ?? []
    }

    private func lastNumber(_ thread: OpenThread) -> Int {
        max(thread.posts.count, state.threads[thread.id.storageKey]?.count ?? 0)
    }

    /// `started` は取得を始めた時点の探しもの。自分のレスが必ず入っている、送信後に始めた取得だけを使う
    private func find(_ started: Search?, in posts: [Post], of id: ThreadID) {
        guard let started, started == searching[id] else { return }
        searching[id] = nil
        let found = posts.filter {
            $0.number > started.after && (!started.firstOnly || $0.number == 1)
                && PostBody.isSameText(started.message, $0.rawBody)
        }
        if found.count == 1 {
            markPosted(found[0].number, id)
            flush()
        }
    }

    private func markPosted(_ number: Int, _ id: ThreadID) {
        if state.threads[id.storageKey] == nil, let sent = sent[id] {
            state.threads[id.storageKey] = ThreadRecord(title: sent.title, host: sent.host, lastModified: nil,
                                                        count: 0, readUpTo: 0, openedAt: now())
        }
        // 書き換える式の中で state を読むと排他違反で落ちるので、先に取り出す
        let mine = state.threads[id.storageKey]?.mine ?? []
        state.threads[id.storageKey]?.mine = mine.union([number])
        state.threads[id.storageKey]?.postedAt = now()
        changed()
    }

    private func reload(afterPostingTo id: ThreadID) async {
        // 送る前から走っている取得には自分のレスが入らないことがあるので、終わるのを待つ
        while loading.contains(.thread(id)) || quiet.contains(.thread(id)) {
            await withCheckedContinuation { waiting[.thread(id), default: []].append($0) }
        }
        let wait = await gate.waitTime(for: .thread(id), now: now(), success: preferences.refreshInterval)
        // 時計の端数で待ち時間が残ると、更新されないまま終わる
        if wait > 0 { await sleep(.seconds(wait + 0.1)) }
        guard let thread, thread.id == id else { return }
        await loadThread(id, host: thread.host, openedAt: now(), manual: false)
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

    // MARK: - 読み込み

    private func loadMenu() async {
        guard loading.insert(.menu).inserted else { return }
        defer { loading.remove(.menu) }
        do {
            let data = try await client.boardMenu()
            let parsed = try BoardMenuParser.parse(data)
            guard !parsed.isEmpty else { throw FetchError.invalidContent }
            categories = parsed
            saveCache(data, "bbsmenu.json")
            followServers()
        } catch {
            // 起動時の保存データの知らせは残す
            if message == nil { fail(.menu, error) }
        }
    }

    // 板のサーバーが引っ越しても読めるように、覚えているサーバー名を板一覧に合わせる
    private func followServers() {
        let favorites = state.favorites.map {
            Board(name: $0.name, host: menuBoard($0.directory)?.host ?? $0.host, directory: $0.directory)
        }
        if favorites != state.favorites {
            state.favorites = favorites
            changed()
        }
        if case .board(let board) = selection, let new = menuBoard(board.directory), new.host != board.host {
            selection = .board(Board(name: board.name, host: new.host, directory: board.directory))
        }
        if let thread, let host = menuBoard(thread.id.board)?.host, host != thread.host { self.thread?.host = host }
        var moved = false
        for index in tabs.indices {
            guard let id = tabs[index].id, let host = menuBoard(id.board)?.host, host != tabs[index].host else { continue }
            tabs[index].host = host
            moved = true
        }
        if moved { saveTabs() }
    }

    private static func directory(_ item: SidebarItem?) -> String? {
        if case .board(let board) = item { board.directory } else { nil }
    }

    private func menuBoard(_ directory: String) -> Board? {
        categories.lazy.flatMap(\.boards).first { $0.directory == directory }
    }

    @discardableResult
    private func loadList(_ board: Board, manual: Bool, auto: Bool = false) async -> TimeInterval {
        let request = Request.list(board.directory)
        // 読み込み中にサーバー名が変わっても同じ板とみなす
        var isSelected: Bool {
            if case .board(let current) = selection { current.directory == board.directory } else { false }
        }
        // 自動の取得中に頼まれたら、その結果を頼まれた分として知らせる
        if !auto, quiet.remove(request) != nil {
            requested[request] = manual
            loading.insert(request)
            return 0
        }
        guard !loading.contains(request), !quiet.contains(request) else { return 0 }
        if auto { quiet.insert(request) } else { loading.insert(request) }
        defer {
            if loading.contains(request) { loading.remove(request) }
            quiet.remove(request)
            requested[request] = nil
            waiting.removeValue(forKey: request)?.forEach { $0.resume() }
        }
        var manual = manual
        var wait = await gate.waitTime(for: request, now: now(), floor: auto ? 30 : 0)
        // 測る間に頼まれていたら、頼まれた分として下限なしで測り直す
        if auto, !quiet.contains(request) {
            manual = requested[request] ?? false
            wait = await gate.waitTime(for: request, now: now())
        }
        guard wait == 0 else {
            if isSelected, !quiet.contains(request) {
                if manual { showWait(wait) } else if listed.isEmpty { explainEmpty(wait, request) }
            }
            return wait
        }
        do {
            let data = try await client.subjects(of: board)
            let threads = SubjectParser.parse(data, board: board.directory)
            guard !threads.isEmpty else { throw FetchError.invalidContent }
            await gate.recordSuccess(request, now: now())
            reasons[request] = nil
            saveCache(data, "\(board.directory)/subject.txt")
            boardLists[board.directory] = (now(), Set(threads.map(\.id.key)))
            if isSelected {
                if stopped[request] != nil { stopped[request] = nil }
                let isAuto = quiet.contains(request)
                // 勢いは時刻で変わるので数えない。並びだけの違いも変化にしない
                let changed = Set(threads) != Set(listed)
                // 差分がなければ、画面を描き直させない
                if !isAuto || threads != listed { listed = threads }
                if isAuto, failure?.request == request, message == failure?.message { message = nil }
                didFetchList(changed, nil, isAuto)
            }
        } catch {
            await gate.recordFailure(request, now: now())
            reasons[request] = Self.message("読み込めませんでした", error)
            if isSelected {
                // 自動の失敗は、止めるときにだけ知らせる
                let isAuto = quiet.contains(request)
                if !isAuto { fail(request, error) }
                didFetchList(false, error, isAuto)
            }
        }
        return 0
    }

    @discardableResult
    private func loadThread(_ id: ThreadID, host: String, openedAt: Date, manual: Bool,
                            auto: Bool = false, countsFailure: Bool = true) async -> TimeInterval? {
        let request = Request.thread(id)
        var isOpen: Bool { thread?.id == id }
        let background = auto || !countsFailure
        // 裏の取得中に頼まれたら、その結果を頼まれた分として知らせる
        if !background, quiet.remove(request) != nil {
            requested[request] = manual
            loading.insert(request)
            return 0
        }
        guard !loading.contains(request), !quiet.contains(request) else { return 0 }
        if background { quiet.insert(request) } else { loading.insert(request) }
        defer {
            if loading.contains(request) { loading.remove(request) }
            quiet.remove(request)
            requested[request] = nil
            waiting.removeValue(forKey: request)?.forEach { $0.resume() }
        }
        var manual = manual
        var wait = await gate.waitTime(for: request, now: now(), success: preferences.refreshInterval,
                                       floor: auto ? 30 : 0)
        // 測る間に頼まれていたら、頼まれた分として下限なしで測り直す
        if background, !quiet.contains(request) {
            manual = requested[request] ?? false
            wait = await gate.waitTime(for: request, now: now(), success: preferences.refreshInterval)
        }
        guard wait == 0 else {
            if isOpen, !quiet.contains(request) { explainWait(wait, id, manual: manual) }
            return wait
        }
        let cached = (try? logs.data(for: id)).map {
            CachedDat(data: $0, lastModified: state.threads[id.storageKey]?.lastModified)
        }
        let started = searching[id]
        var added = false
        fetchedAt[id] = now()
        do {
            let result = try await client.dat(host: host, id: id, cached: cached)
            await gate.recordSuccess(request, now: now())
            reasons[request] = nil
            // 取れたのだから、過去ログではなかった
            if result != .gone, state.gone.contains(id.storageKey) {
                state.gone.remove(id.storageKey)
                changed()
                if isOpen {
                    thread?.isGone = false
                    if message == Self.goneNotice { message = nil }
                }
            }
            switch result {
            case .unchanged:
                // 送信中の取得で自分のレスが届いていると、送った後の取得は変化なしになる
                if started != nil, let data = cached?.data {
                    find(started, in: await Self.parse(data).posts, of: id)
                }
            case .gone:
                if state.gone.insert(id.storageKey).inserted { changed() }
                if isOpen {
                    thread?.isGone = true
                    notice = Self.goneNotice
                }
            case .updated(let dat):
                let log = await Self.parse(dat.data)
                var lastModified = dat.lastModified
                do {
                    if !isDiscarded { try logs.save(dat.data, for: id) }
                } catch {
                    // ログがないのに日時だけ覚えると、次の取得で続きが欠ける
                    lastModified = nil
                    saveFailed(error)
                }
                // これより後の番号が、新しく届いたレス
                let previous = state.threads[id.storageKey]?.count ?? 0
                remember(id, host: host, log: log, lastModified: lastModified, openedAt: openedAt)
                if isOpen {
                    added = log.posts.count > thread?.posts.count ?? 0
                    show(log, auto: quiet.contains(request))
                }
                find(started, in: log.posts, of: id)
                // 自分のレスの番号が分かった後で調べる
                report(log.posts, of: id, after: previous)
            }
            if isOpen {
                if stopped[request] != nil { stopped[request] = nil }
                let auto = quiet.contains(request)
                // 自動の取得が成功したら、前の失敗の知らせは古い
                if auto, failure?.request == request, message == failure?.message { message = nil }
                didFetch(added, nil, auto)
            }
        } catch {
            await gate.recordFailure(request, now: now())
            reasons[request] = Self.message("読み込めませんでした", error)
            if isOpen {
                let auto = quiet.contains(request)
                // 自動の失敗は、止めるときにだけ知らせる
                if !auto { fail(request, error) }
                if !auto || countsFailure { didFetch(false, error, auto) }
            }
            return nil
        }
        return 0
    }

    /// 間隔待ちで取らないとき。黙って空白や知らせなしにしない
    private func explainWait(_ wait: TimeInterval, _ id: ThreadID, manual: Bool) {
        if manual {
            showWait(wait)
        } else if isGone(id) {
            notice = Self.goneNotice
        } else if thread?.posts.isEmpty == true {
            explainEmpty(wait, .thread(id))
        }
    }

    /// 見せるものがないときは、前の失敗の理由（なければ残りの秒数）を出す
    private func explainEmpty(_ wait: TimeInterval, _ request: Request) {
        if let message = reasons[request] {
            notice = message
            failure = (message, request)
        } else {
            showWait(wait)
        }
    }

    private func show(_ log: ThreadLog, auto: Bool = false) {
        guard var open = thread else { return }
        if log.posts.count != open.posts.count {
            open.isAutoUpdate = auto
            let next = (state.threads[open.id.storageKey]?.readUpTo ?? 0) + 1
            open.firstUnread = next <= log.posts.count ? next : nil
        }
        if !log.title.isEmpty { open.title = log.title }
        open.posts = log.posts
        // 同じ内容なら渡し直さない
        if open.posts != thread?.posts || open.title != thread?.title { thread = open }
        if tabs[tabIndex].title != open.title {
            tabs[tabIndex].title = open.title
            saveTabs()
        }
    }

    private func remember(_ id: ThreadID, host: String, log: ThreadLog, lastModified: String?, openedAt: Date) {
        var record = state.threads[id.storageKey]
            ?? ThreadRecord(title: log.title, host: host, lastModified: nil, count: 0, readUpTo: 0, openedAt: openedAt)
        if !log.title.isEmpty { record.title = log.title }
        record.host = host
        record.lastModified = lastModified
        record.count = log.posts.count
        if state.threads[id.storageKey] != record {
            state.threads[id.storageKey] = record
            changed()
        }
        if selection == .saved, let index = listed.firstIndex(where: { $0.id == id }) {
            listed[index] = ThreadSummary(id: id, title: record.title, count: record.count)
        }
    }

    private func savedThreads() -> [ThreadSummary] {
        state.threads.sorted { $0.value.openedAt > $1.value.openedAt }.compactMap { key, record in
            guard let id = Self.threadID(key), logs.contains(id) else { return nil }
            return ThreadSummary(id: id, title: record.title, count: record.count)
        }
    }

    private static func threadID(_ storageKey: String) -> ThreadID? {
        let parts = storageKey.split(separator: "/").map(String.init)
        return parts.count == 2 ? ThreadID(board: parts[0], key: parts[1]) : nil
    }

    @concurrent private nonisolated static func parse(_ data: Data) async -> ThreadLog {
        DatParser.parse(data)
    }

    // MARK: - 保存

    private func changed() {
        unsaved = true
        guard canSave, saveTask == nil else { return }
        saveTask = Task {
            try? await Task.sleep(for: saveDelay)
            if !Task.isCancelled { flush() }
        }
    }

    private func cache(_ path: String) -> Data? {
        try? Data(contentsOf: directory.appending(path: "cache/\(path)"))
    }

    private func saveCache(_ data: Data, _ path: String) {
        guard !isDiscarded else { return }
        let file = directory.appending(path: "cache/\(path)")
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file, options: .atomic)
        } catch {
            saveFailed(error)
        }
    }

    // MARK: - 知らせる文

    private static let goneNotice = "このスレは過去ログになりました"

    private func fail(_ request: Request, _ error: any Error) {
        let message = Self.message("読み込めませんでした", error)
        notice = message
        failure = (message, request)
    }

    private func saveFailed(_ error: any Error) {
        notice = "保存できませんでした（\(error.localizedDescription)）"
    }

    private func showWait(_ wait: TimeInterval) {
        waitNotice = Self.waitMessage(wait)
        notice = waitNotice
    }

    private static func waitMessage(_ wait: TimeInterval) -> String {
        "あと \(Int(wait.rounded(.up))) 秒で更新できます"
    }

    private static func message(_ prefix: String, _ error: any Error) -> String {
        let reason: String
        switch error {
        case let error as PostError: return error.localizedDescription
        case let error as URLError where error.code == .notConnectedToInternet: return "インターネットに接続できません"
        case let error as URLError: reason = "\(error.code.rawValue)"
        case FetchError.http(let status): reason = "\(status)"
        case FetchError.tooLarge: reason = "応答が大きすぎます"
        case FetchError.invalidAddress: reason = "アドレスが正しくありません"
        case FetchError.invalidContent: reason = "5ch の応答が正しくありません"
        default: reason = error.localizedDescription
        }
        return "\(prefix)（\(reason)）"
    }
}
