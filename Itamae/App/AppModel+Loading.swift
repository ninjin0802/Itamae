import Foundation
import ItamaeCore

extension AppModel {
    // MARK: - 読み込み

    func loadMenu() async {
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

    static func directory(_ item: SidebarItem?) -> String? {
        if case .board(let board) = item { board.directory } else { nil }
    }

    func menuBoard(_ directory: String) -> Board? {
        categories.lazy.flatMap(\.boards).first { $0.directory == directory }
    }

    @discardableResult
    func loadList(_ board: Board, manual: Bool, auto: Bool = false) async -> TimeInterval {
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
    func loadThread(_ id: ThreadID, host: String, openedAt: Date, manual: Bool,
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

    func show(_ log: ThreadLog, auto: Bool = false) {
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

    func remember(_ id: ThreadID, host: String, log: ThreadLog, lastModified: String?, openedAt: Date) {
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

    func savedThreads() -> [ThreadSummary] {
        state.threads.sorted { $0.value.openedAt > $1.value.openedAt }.compactMap { key, record in
            guard let id = Self.threadID(key), logs.contains(id) else { return nil }
            return ThreadSummary(id: id, title: record.title, count: record.count)
        }
    }

    static func threadID(_ storageKey: String) -> ThreadID? {
        let parts = storageKey.split(separator: "/").map(String.init)
        return parts.count == 2 ? ThreadID(board: parts[0], key: parts[1]) : nil
    }

    @concurrent nonisolated static func parse(_ data: Data) async -> ThreadLog {
        DatParser.parse(data)
    }
}
