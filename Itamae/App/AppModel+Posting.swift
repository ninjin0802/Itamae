import Foundation
import ItamaeCore

extension AppModel {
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
        dismissPost(id)
    }

    /// 書き込めなかったことを見たうえで取りやめた（確認の `やめる`、欄を閉じる）。待たせている更新の入れ替えが進む。
    /// 送信中は、終了を待つ側が使うので消さない
    func dismissPost(_ id: ThreadID) {
        if !isSending, case .post(id, _) = unsent { unsent = nil }
    }

    func dismissThread() {
        if !isSending, unsent == .thread { unsent = nil }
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
        dismissThread()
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
    func find(_ started: Search?, in posts: [Post], of id: ThreadID) {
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
}
