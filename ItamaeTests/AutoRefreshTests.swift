import AppKit
import ItamaeCore
import Testing
@testable import Itamae

/// 待ちを手で進める自動更新
@MainActor private final class Timed {
    let s = Screen()
    let auto: AutoRefresh
    var visible = true
    /// 頼まれた待ちの秒数
    private(set) var waits: [Double] = []
    private var sleepers: [CheckedContinuation<Void, Never>?] = []

    init(on: Bool = true) {
        s.preferences.autoRefresh = on
        weak var this: Timed?
        auto = AutoRefresh(model: s.model, preferences: s.preferences, now: { this?.s.now ?? Date() })
        this = self
        auto.isWindowVisible = { this?.visible ?? false }
        auto.sleep = { duration in
            await withCheckedContinuation { continuation in
                guard let this else { return continuation.resume() }
                this.waits.append(Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18)
                this.sleepers.append(continuation)
            }
        }
    }

    var isIdle: Bool { auto.timer == nil }
    var requests: Int { get async { await s.transport.requests.count } }

    func open(_ count: Int = 3, _ id: ThreadID = viewA) async throws {
        await s.transport.set(datURL(id), dat(count))
        let before = waits.count
        await s.model.open(id, host: host)
        try await s.wait { self.waits.count > before }
        await settle()
    }

    /// 取り消された予定の後ろにある、今の予定が待ちに入るまで譲る
    func settle() async {
        for _ in 0..<50 { await Task.yield() }
    }

    private func resume(_ n: Int) {
        sleepers[n]?.resume()
        sleepers[n] = nil
    }

    /// 今の予定を実行して、取得が終わるまで待つ
    func fire() async throws {
        await settle()
        let count = waits.count, before = await requests
        s.now += waits[count - 1]
        resume(count - 1)
        for _ in 0..<500 {
            if await requests > before, !s.model.isLoadingThread, isIdle || waits.count > count { return await settle() }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("取得が終わらない")
    }

    /// 取り消された予定も含めて、すべて起こす
    func resumeAll() { sleepers.indices.forEach(resume) }

    func clean() {
        visible = false
        auto.schedule()
        resumeAll()
        s.clean()
    }
}

@MainActor struct AutoRefreshTests {
    @Test func 設定は初めオフで覚えて戻せる() {
        let s = Screen(); defer { s.clean() }
        #expect(!s.preferences.autoRefresh && !s.preferences.autoScroll)
        s.preferences.autoRefresh = true
        s.preferences.autoScroll = true
        let saved = Preferences(defaults: UserDefaults(suiteName: s.suite)!)
        #expect(saved.autoRefresh && saved.autoScroll)
        s.preferences.reset()
        #expect(!s.preferences.autoRefresh && !s.preferences.autoScroll)
    }

    @Test func 新着がなければ間隔を延ばしあれば30秒に戻す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        #expect(t.waits.last == 30)
        for wait in [60.0, 120, 120] {
            try await t.fire()
            #expect(t.waits.last == wait)
        }
        await t.s.transport.set(datURL(viewA), dat(5))
        try await t.fire()
        #expect(t.waits.last == 30 && t.s.model.thread?.posts.count == 5)
    }

    @Test func 手動で更新したらそこから数え直す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        try await t.fire()
        #expect(t.waits.last == 60)
        t.s.now += 20
        await t.s.model.refresh()
        await t.settle()
        #expect(t.waits.last == 30)
    }

    @Test func 続けて3回失敗したら止めて1回だけ知らせ手動の成功で再開する() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        for wait in [60.0, 120] {
            try await t.fire()
            #expect(t.waits.last == wait && t.s.model.notice == nil)
        }
        try await t.fire()
        #expect(t.isIdle && t.s.preferences.autoRefresh)
        #expect(t.s.model.notice == "自動更新を止めました。インターネットに接続できません" && t.s.model.canRetry)
        t.auto.schedule()
        #expect(t.isIdle)

        await t.s.transport.set(datURL(viewA), dat(3))
        t.s.now += 300
        await t.s.model.retry()
        #expect(!t.isIdle && t.s.model.notice == nil)
        try await t.s.wait { t.waits.last == 30 }
    }

    @Test func 自動の更新が成功したら前の失敗の知らせを消す() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        t.s.now += 11
        await t.s.model.refresh()
        #expect(t.s.model.notice != nil)
        await t.s.transport.set(datURL(viewA), dat(3))
        try await t.s.wait { t.waits.last == 60 }
        try await t.fire()
        #expect(t.s.model.notice == nil)
    }

    @Test func 過去ログと1000レスでは止まる() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.setStatus(datURL(viewA), 404)
        try await t.fire()
        #expect(t.s.model.thread?.isGone == true && t.isIdle)

        await t.s.transport.set(datURL(viewB), dat(1000) { "\($0)" })
        await t.s.model.open(viewB, host: host)
        #expect(t.s.model.thread?.posts.count == 1000)
        t.auto.schedule()
        #expect(t.isIdle)
    }

    @Test func 見えない間は待たず見えたら過ぎていればすぐ取る() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        t.visible = false
        t.auto.schedule()
        #expect(t.isIdle)
        t.s.now += 10
        t.visible = true
        t.auto.schedule()
        try await t.s.wait { t.waits.last == 20 }

        t.auto.screensAsleep = true
        #expect(t.isIdle)
        t.s.now += 100
        t.auto.screensAsleep = false
        try await t.s.wait { t.waits.last == 0 }
    }

    @Test func スレを切り替えたら前のスレの予定は残らない() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open(3, viewA)
        try await t.fire()
        t.s.now += 1
        try await t.open(2, viewB)
        #expect(t.waits.last == 30)
        let before = await t.requests
        t.s.now += 200
        // 取り消した前の予定を起こしても、何も取らない
        try await t.fire()
        #expect(await t.s.transport.requests.dropFirst(before) == [datURL(viewB)])
    }

    @Test func 失敗の間隔の待ちが残っていても予定は途切れない() async throws {
        let t = Timed(); defer { t.clean() }
        try await t.open()
        await t.s.transport.remove(datURL(viewA))
        for wait in [11.0, 11, 21] {
            t.s.now += wait
            await t.s.model.refresh()
        }
        try await t.open(2, viewB)
        await t.s.model.open(viewA, host: host)
        try await t.s.wait { t.s.model.thread?.id == viewA && t.waits.last == 30 }
        await t.settle()
        let count = t.waits.count, before = await t.requests
        t.s.now += 30
        t.resumeAll()
        try await t.s.wait { t.waits.count > count }
        #expect(await t.requests == before && !t.isIdle)
    }

    @Test func オフの間の失敗は数えない() async throws {
        let t = Timed(on: false); defer { t.clean() }
        await t.s.model.open(viewA, host: host)
        for wait in [11.0, 11, 21] {
            t.s.now += wait
            await t.s.model.refresh()
        }
        t.s.preferences.autoRefresh = true
        try await t.s.wait { !t.isIdle }
    }

    @Test func オフなら予定がなくオンにすると始まる() async throws {
        let t = Timed(on: false); defer { t.clean() }
        await t.s.transport.set(datURL(viewA), dat(3))
        await t.s.model.open(viewA, host: host)
        #expect(t.isIdle && t.waits.isEmpty)
        t.s.preferences.autoRefresh = true
        try await t.s.wait { t.waits.last == 30 }
        t.s.preferences.autoRefresh = false
        try await t.s.wait { t.isIdle }
    }
}

@MainActor struct AutoScrollTests {
    /// 自動スクロールがオンで、末尾を見ている状態
    private func screen(_ count: Int = 30, tree: Bool = false) async throws -> (Screen, () -> [CGFloat]) {
        let s = Screen()
        s.preferences.autoScroll = true
        s.preferences.showsTree = tree
        var moved: [CGFloat] = []
        s.controller.reducesMotion = { false }
        s.controller.animate = { scroll, y, done in
            moved.append(y)
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
            done()
        }
        await s.transport.set(datURL(viewA), dat(count))
        try await s.open(viewA, count: count)
        s.scroll(to: s.controller.text.frame.height - s.height)
        return (s, { moved })
    }

    private func arrive(_ s: Screen, _ count: Int = 40) async throws {
        await s.transport.set(datURL(viewA), dat(count))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == count }
    }

    private func bottom(_ s: Screen) -> CGFloat { s.controller.text.frame.height - s.height }

    @Test func 末尾を見ていれば新着まで滑らかに動き既読が進む() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.readWait = {}
        try await arrive(s)
        #expect(moved() == [bottom(s)] && s.y == bottom(s))
        try await s.wait { s.readUpTo == 40 }
    }

    @Test func 視差効果を減らすなら動きを付けずに移る() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.reducesMotion = { true }
        try await arrive(s)
        #expect(moved().isEmpty && s.y == bottom(s))
    }

    @Test func 途中を読んでいれば動かさず末尾に戻ればまた付いていく() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        try await arrive(s)
        #expect(moved().isEmpty && abs(s.gap(20) - 5) < 1)
        s.scroll(to: bottom(s))
        try await arrive(s, 45)
        #expect(moved() == [bottom(s)])
    }

    @Test func オフと選択中とポップアップ中と入力中は動かさない() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        var count = 30
        func stays() async throws {
            s.scroll(to: bottom(s))
            let y = s.y
            count += 2
            try await arrive(s, count)
            #expect(moved().isEmpty && abs(s.y - y) < 1)
        }
        s.preferences.autoScroll = false
        try await stays()
        s.preferences.autoScroll = true

        s.controller.text.setSelectedRange(NSRange(location: 0, length: 3))
        try await stays()
        #expect(s.controller.text.selectedRange().length == 3)
        s.controller.text.setSelectedRange(NSRange(location: 0, length: 0))

        s.controller.openCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        s.controller.composer.body.insertText("書きかけ", replacementRange: NSRange(location: 0, length: 0))
        try await stays()
        s.controller.closeCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        s.scroll(to: bottom(s))
        try await arrive(s, count + 2)
        #expect(moved() == [bottom(s)])
    }

    @Test func 書き込み欄にフォーカスがあっても本文が空なら付いていく() async throws {
        let (s, moved) = try await screen(); defer { s.clean() }
        s.controller.openCompose()
        s.controller.view.layoutSubtreeIfNeeded()
        #expect(s.window.firstResponder === s.controller.composer.body)
        s.scroll(to: bottom(s))
        try await arrive(s)
        #expect(moved() == [bottom(s)])
    }

    @Test func ポップアップが出ている間は動かさない() async throws {
        let s = Screen(); defer { s.clean() }
        s.preferences.autoScroll = true
        s.controller.reducesMotion = { true }
        await s.transport.set(datURL(viewA), dat(30) { $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        try await s.open(viewA, count: 30)
        s.scroll(to: bottom(s))
        s.controller.select(post: 30)
        s.controller.showReferences()
        #expect(s.controller.popover != nil)
        let y = s.y
        await s.transport.set(datURL(viewA), dat(40) { $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 40 }
        #expect(abs(s.y - y) < 1)
    }

    @Test func ツリーでは動かさない() async throws {
        let (s, moved) = try await screen(tree: true); defer { s.clean() }
        let gap = s.gap(30)
        try await arrive(s)
        #expect(moved().isEmpty && abs(s.gap(30) - gap) < 1)
    }

    @Test func ツリーで選択中に自動で届いた新着は選択が外れるまで組み直さない() async throws {
        let (s, _) = try await screen(tree: true); defer { s.clean() }
        let text = s.controller.text
        text.setSelectedRange(NSRange(location: 0, length: 3))
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 31
        _ = await s.model.autoRefresh()
        #expect(s.model.thread?.posts.count == 40)
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.controller.ranges.count == 30 && text.selectedRange().length == 3)
        text.setSelectedRange(NSRange(location: 0, length: 0))
        try await s.wait { s.controller.ranges.count == 40 }

        // 手動の更新は、選んでいてもすぐ出す
        text.setSelectedRange(NSRange(location: 0, length: 3))
        try await arrive(s, 45)
    }

    @Test func 組み直しを何十回続けても読んでいた位置がずれない() async throws {
        let (s, _) = try await screen(tree: true); defer { s.clean() }
        s.scroll(to: s.controller.top(of: 20)! - 5)
        for count in 31...70 { try await arrive(s, count) }
        #expect(abs(s.gap(20) - 5) < 0.3, "\(s.gap(20))")
    }
}
