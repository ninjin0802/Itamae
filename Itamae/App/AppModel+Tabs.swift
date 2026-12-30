import Foundation
import ItamaeCore

extension AppModel {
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

    func saveTabs() {
        let kept = tabs.filter { $0.id != nil }
        let saved = kept.compactMap { tab in tab.id.map { SavedTab(thread: $0.storageKey, host: tab.host, title: tab.title) } }
        let key = tab?.id == nil ? beforeEmpty : tab?.key
        let selected = kept.isEmpty ? nil : kept.firstIndex { $0.key == key } ?? kept.count - 1
        guard state.tabs != saved || state.selectedTab != selected else { return }
        state.tabs = saved
        state.selectedTab = selected
        changed()
    }
}
