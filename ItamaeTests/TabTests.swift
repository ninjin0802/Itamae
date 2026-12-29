import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private let viewC = ThreadID(board: "soft", key: "1700000003")!

private extension Main {
    var bar: TabBar { posts.tabBar }
    var shown: ThreadID? { model.thread?.id }
    var ids: [ThreadID?] { model.tabs.map { $0.id as ThreadID? } }

    /// 開いて、本文が出るまで待つ
    func show(_ id: ThreadID, _ count: Int, newTab: Bool = false) async throws {
        await transport.set(datURL(id), dat(count))
        await model.open(id, host: host, newTab: newTab)
        try await wait { shown == id && posts.ranges.count == count }
    }

    func go(tab index: Int, count: Int) async throws {
        await model.selectTab(index)
        try await wait { shown == ids[index] && posts.ranges.count == count }
    }

    func gap(_ number: Int) -> CGFloat { (posts.top(of: number) ?? .infinity) - y }

    func entry(_ menu: String, _ title: String) throws -> NSMenuItem {
        try #require(NSApp.mainMenu?.item(withTitle: menu)?.submenu?.item(withTitle: title))
    }

    func event(_ type: NSEvent.EventType, at point: NSPoint, _ flags: NSEvent.ModifierFlags = []) throws -> NSEvent {
        try #require(NSEvent.mouseEvent(with: type, location: point, modifierFlags: flags, timestamp: 0,
                                        windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0,
                                        clickCount: 1, pressure: 1))
    }

    func layout() { controller.window!.contentView!.layoutSubtreeIfNeeded() }
}

extension ToolbarTests {
    @Test func 新しいタブは末尾に足して開いているスレならそのタブへ移る() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.show(viewB, 2)
        // ふつうに開くと、今のタブが入れ替わる
        #expect(m.ids == [viewB])
        try await m.show(viewA, 3, newTab: true)
        #expect(m.ids == [viewB, viewA] && m.model.tabIndex == 1)
        for newTab in [false, true] {
            await m.model.open(viewB, host: host, newTab: newTab)
            #expect(m.ids == [viewB, viewA] && m.model.tabIndex == 0 && m.shown == viewB)
            await m.model.selectTab(1)
        }
    }

    @Test func タブは20個までで超えるときは知らせる() async throws {
        let m = Main(); defer { m.clean() }
        for index in 0..<21 {
            await m.model.open(ThreadID(board: "soft", key: "\(1700000100 + index)")!, host: host, newTab: true)
        }
        #expect(m.model.tabs.count == 20 && m.model.tabIndex == 19)
        #expect(m.shown?.key == "1700000119")
        #expect(m.model.notice == "タブは 20 個までです。どれかを閉じてから開いてください")
    }

    @Test func 閉じると右隣を見せて並びを変えても見ているタブは同じ() async throws {
        let m = Main(); defer { m.clean() }
        for id in [viewA, viewB, viewC] { await m.model.open(id, host: host, newTab: true) }
        await m.model.selectTab(1)
        await m.model.closeTab(1)
        #expect(m.ids == [viewA, viewC] && m.shown == viewC)
        await m.model.closeTab(0)
        #expect(m.ids == [viewC] && m.model.tabIndex == 0 && m.shown == viewC)
        // 最後の1つを閉じると、何も開いていない状態になる
        await m.model.closeTab(0)
        #expect(m.ids.isEmpty && m.shown == nil && !m.model.canGo(-1))
        await m.model.open(viewC, host: host)
        await m.model.open(viewA, host: host, newTab: true)
        m.model.moveTab(from: 1, to: 0)
        #expect(m.ids == [viewA, viewC] && m.model.tabIndex == 0 && m.shown == viewA)
        await m.model.selectAdjacentTab(-1)
        #expect(m.shown == viewC)
        await m.model.selectAdjacentTab(1)
        #expect(m.shown == viewA)
    }

    @Test func 履歴はタブごとに持つ() async throws {
        let m = Main(); defer { m.clean() }
        await m.model.open(viewA, host: host)
        await m.model.open(viewB, host: host)
        await m.model.open(viewC, host: host, newTab: true)
        #expect(!m.model.canGo(-1))
        await m.model.selectTab(0)
        #expect(m.model.canGo(-1) && !m.model.canGo(1))
        await m.model.go(-1)
        #expect(m.ids == [viewA, viewC] && m.shown == viewA)
    }

    @Test func タブを切り替えると読んでいた番号とずれに戻る() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 60)
        m.scroll(to: try #require(m.posts.top(of: 30)) + 7)
        let before = m.gap(30)
        try await m.show(viewB, 40, newTab: true)
        m.scroll(to: try #require(m.posts.top(of: 20)) - 5)
        let other = m.gap(20)
        try await m.go(tab: 0, count: 60)
        try await m.wait { abs(m.gap(30) - before) < 1 }
        try await m.go(tab: 1, count: 40)
        try await m.wait { abs(m.gap(20) - other) < 1 }
        // 先頭にいたタブは、先頭に戻る
        m.scroll(to: 0)
        try await m.go(tab: 0, count: 60)
        try await m.go(tab: 1, count: 40)
        #expect(m.y == 0)
    }

    @Test func 切り替えた後に届いた前のタブの応答は混ざらない() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.show(viewB, 2, newTab: true)
        await m.transport.set(datURL(viewA), dat(5))
        await m.transport.hold(datURL(viewA))
        m.now += 11
        let task = Task { await m.model.selectTab(0) }
        await m.transport.waitFor(datURL(viewA))
        await m.model.selectTab(1)
        await m.transport.release(datURL(viewA))
        await task.value
        #expect(m.shown == viewB && m.model.thread?.posts.count == 2)
        try await m.wait { m.posts.ranges.count == 2 }
    }

    @Test func タブは保存して次の起動で見せるタブだけを取得する() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.show(viewB, 2, newTab: true)
        await m.model.selectTab(0)
        m.model.flush()
        let transport = DatTransport()
        await transport.set(datURL(viewA), dat(3))
        let model = AppModel(directory: m.folder, transport: transport, preferences: m.preferences, version: "0.1.0",
                             now: { Date(timeIntervalSince1970: 1_900_000_000) })
        #expect(model.tabs.map(\.id) == [viewA, viewB] && model.tabIndex == 0 && model.thread == nil)
        await model.restoreTabs()
        #expect(model.thread?.id == viewA && model.thread?.posts.count == 3)
        #expect(await transport.requests == [datURL(viewA)])
    }

    @Test func タブの列は1つでも出て選ぶ閉じるドラッグができる() async throws {
        let m = Main(); defer { m.clean() }
        #expect(m.bar.isHidden)
        try await m.show(viewA, 3)
        try await m.wait { !m.bar.isHidden && m.bar.items.count == 1 }
        try await m.show(viewB, 2, newTab: true)
        try await m.wait { !m.bar.isHidden && m.bar.items.count == 2 }
        #expect(m.bar.items.map(\.title) == ["題", "題"] && m.bar.items.map(\.isSelected) == [false, true])
        #expect(m.bar.items[0].accessibilityPerformPress())
        try await m.wait { m.shown == viewA && m.bar.items.map(\.isSelected) == [true, false] }

        m.layout()
        func center(_ index: Int) -> NSPoint {
            let item = m.bar.items[index]
            return item.convert(NSPoint(x: 20, y: item.bounds.midY), to: nil)
        }
        // 右のタブへドラッグすると入れ替わる
        let first = m.bar.items[0]
        first.mouseDown(with: try m.event(.leftMouseDown, at: center(0)))
        first.mouseUp(with: try m.event(.leftMouseUp, at: center(1)))
        #expect(m.ids == [viewB, viewA] && m.shown == viewA)

        try await m.wait { m.bar.items.map(\.isSelected) == [false, true] }
        m.layout()
        let bitmap = try #require(m.bar.bitmapImageRepForCachingDisplay(in: m.bar.bounds))
        m.bar.cacheDisplay(in: m.bar.bounds, to: bitmap)
        Attachment.record(try #require(bitmap.representation(using: .png, properties: [:])), named: "tabs.png")

        m.bar.items[0].close.performClick(nil)
        try await m.wait { m.ids == [viewA] && !m.bar.isHidden && m.bar.items.count == 1 }
    }

    @Test func 右端の足すボタンは新しいタブと同じ決まりで足し多くても見えている() async throws {
        let m = Main(); defer { m.clean() }
        let add = m.bar.add
        #expect(add.accessibilityLabel() == "新しいタブ" && add.toolTip?.contains("⌘T") == true)
        try await m.show(viewA, 3)
        try await m.wait { !m.bar.isHidden }
        add.performClick(nil)
        add.performClick(nil)
        #expect(m.ids == [viewA, nil] && m.model.tabIndex == 1)
        for index in 0..<19 {
            await m.model.open(ThreadID(board: "soft", key: "\(1700000100 + index)")!, host: host, newTab: true)
        }
        try await m.wait { m.bar.items.count == 20 }
        m.layout()
        let frame = add.convert(add.bounds, to: m.bar)
        #expect(!add.isHidden && frame.width > 0 && m.bar.bounds.contains(frame), "\(frame) \(m.bar.bounds)")
        add.performClick(nil)
        #expect(m.model.tabs.count == 20 && m.model.notice == "タブは 20 個までです。どれかを閉じてから開いてください")
    }

    @Test(arguments: [false, true]) func 最後のタブを閉じても下書きと変換中の文字は残る(marked: Bool) async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.wait { m.bar.items.count == 1 }
        m.posts.openCompose()
        let body = m.posts.composer.body
        body.insertText("下書き", replacementRange: NSRange(location: 0, length: 0))
        if marked {
            body.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0),
                               replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        m.bar.items[0].close.performClick(nil)
        try await m.wait { m.ids.isEmpty && m.shown == nil && !m.posts.isComposeOpen && m.bar.isHidden }
        try await m.wait { m.posts.ranges.isEmpty }
        #expect(m.model.draft(for: viewA).message == (marked ? "下書きへんかん" : "下書き"))
    }

    @Test func 取得中に最後のタブを閉じたら応答が届いても開かない() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set(datURL(viewA), dat(3))
        await m.transport.hold(datURL(viewA))
        let task = Task { await m.model.open(viewA, host: host) }
        await m.transport.waitFor(datURL(viewA))
        await m.model.closeTab(0)
        await m.transport.release(datURL(viewA))
        await task.value
        #expect(m.ids.isEmpty && m.shown == nil && !m.model.isLoading)
    }

    @Test func 閉じるキーはタブが2つ以上ならタブを閉じる() async throws {
        let m = Main(); defer { m.clean() }
        let close = try m.entry("ファイル", "閉じる")
        let window = m.controller.window!
        window.orderBack(nil)
        try await m.show(viewA, 3)
        try await m.show(viewB, 2, newTab: true)
        window.performClose(close)
        try await m.wait { m.ids == [viewA] }
        #expect(window.isVisible)
        window.performClose(close)
        #expect(!window.isVisible)
    }

    @Test func コントロールとタブのキーで次と前のタブへ移る() async throws {
        let m = Main(); defer { m.clean() }
        for id in [viewA, viewB, viewC] { await m.model.open(id, host: host, newTab: true) }
        func press(_ characters: String, _ flags: NSEvent.ModifierFlags) throws {
            m.controller.window!.sendEvent(try #require(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: m.controller.window!.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 48)))
        }
        try press("\t", .control)
        try await m.wait { m.shown == viewA }
        try press("\u{19}", [.control, .shift])
        try await m.wait { m.shown == viewC }
        for (title, key, flags) in [("次のタブ", "\t", NSEvent.ModifierFlags.control),
                                    ("前のタブ", "\u{19}", [.control, .shift])] {
            let item = try m.entry("移動", title)
            #expect(item.keyEquivalent == key && item.keyEquivalentModifierMask == flags)
        }
    }

    @Test func スレ一覧はコマンドと右クリックで新しいタブに開く() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set("https://egg.5ch.io/soft/subject.txt",
                              "\(viewA.key).dat<>A (3)\n\(viewB.key).dat<>B (2)\n")
        for (id, count) in [(viewA, 3), (viewB, 2), (viewC, 1)] { await m.transport.set(datURL(id), dat(count)) }
        await m.model.select(.board(Board(name: "板", host: host, directory: "soft")))
        let list = m.controller.threadList
        list.view.layoutSubtreeIfNeeded()
        try await m.wait { list.table.numberOfRows == 2 }
        try await m.show(viewC, 1)
        func point(_ row: Int) -> NSPoint {
            let rect = list.table.rect(ofRow: row)
            return list.table.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
        }
        let row = list.rows.firstIndex { $0.id == viewA }!
        list.table.mouseDown(with: try m.event(.leftMouseDown, at: point(row), .command))
        try await m.wait { m.ids == [viewC, viewA] && m.shown == viewA }

        let other = list.rows.firstIndex { $0.id == viewB }!
        let menu = try #require(list.table.menu(for: try m.event(.rightMouseDown, at: point(other))))
        #expect(menu.items.map(\.title) == ["新しいタブで開く"])
        menu.performActionForItem(at: 0)
        try await m.wait { m.ids == [viewC, viewA, viewB] && m.shown == viewB }

    }

    @Test func 本文のスレのリンクはコマンドと右クリックで新しいタブに開く() async throws {
        let m = Main(); defer { m.clean() }
        let links = [viewB, viewC].map { "https://egg.5ch.io/test/read.cgi/soft/\($0.key)/" }
        await m.transport.set(datURL(viewA), dat(1) { _ in links.joined(separator: " <br> ") })
        await m.model.open(viewA, host: host)
        try await m.wait { m.posts.ranges.count == 1 }
        m.layout()
        func point(_ link: String) throws -> NSPoint {
            let range = (m.posts.text.string as NSString).range(of: link)
            let rect = try #require(m.posts.rects(range).first)
            return m.posts.text.convert(NSPoint(x: rect.minX + 20, y: rect.midY), to: nil)
        }
        m.posts.text.mouseDown(with: try m.event(.leftMouseDown, at: point(links[0]), .command))
        try await m.wait { m.ids == [viewA, viewB] && m.shown == viewB }

        try await m.go(tab: 0, count: 1)
        m.layout()
        let menu = try #require(m.posts.text.menu(for: try m.event(.rightMouseDown, at: point(links[1]))))
        let index = menu.indexOfItem(withTitle: "新しいタブで開く")
        try #require(index >= 0)
        menu.performActionForItem(at: index)
        try await m.wait { m.ids == [viewA, viewB, viewC] && m.shown == viewC }
    }

    @Test func コマンドTは空のタブを右端に足し次に選んだスレがそこに出る() async throws {
        let m = Main(); defer { m.clean() }
        let item = try m.entry("ファイル", "新しいタブ")
        #expect(item.keyEquivalent == "t" && !m.controller.validateMenuItem(item))
        try await m.show(viewA, 3)
        #expect(m.controller.validateMenuItem(item))
        NSApp.sendAction(try #require(item.action), to: m.controller, from: item)
        #expect(m.ids == [viewA, nil] && m.model.tabIndex == 1 && m.model.thread == nil)
        try await m.wait { m.bar.items.map(\.title) == ["題", "新しいタブ"] && !m.posts.placeholder.isHidden
            && m.posts.scroll.isHidden && m.posts.text.string.isEmpty }
        // 空のタブは1つまで
        m.model.newTab()
        #expect(m.ids == [viewA, nil])
        try await m.show(viewB, 2)
        #expect(m.ids == [viewA, viewB] && m.model.tabIndex == 1 && !m.model.canGo(-1))
        // 「新しいタブで開く」も、空のタブがあればそこに出る
        m.model.newTab()
        try await m.show(viewC, 1, newTab: true)
        #expect(m.ids == [viewA, viewB, viewC])
    }

    @Test func 空のタブは離れるか閉じると消える() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.show(viewB, 2, newTab: true)
        m.model.newTab()
        await m.model.selectTab(0)
        #expect(m.ids == [viewA, viewB] && m.shown == viewA)
        m.model.newTab()
        await m.model.open(viewB, host: host)
        #expect(m.ids == [viewA, viewB] && m.shown == viewB)
        for step in [1, -1] {
            m.model.newTab()
            await m.model.selectAdjacentTab(step)
            #expect(m.ids == [viewA, viewB] && m.shown == (step == 1 ? viewA : viewB))
        }
        // ×と⌘W
        m.model.newTab()
        await m.model.closeTab(2)
        #expect(m.ids == [viewA, viewB] && m.shown == viewB)
        m.model.newTab()
        m.controller.window!.performClose(try m.entry("ファイル", "閉じる"))
        try await m.wait { m.ids == [viewA, viewB] && m.shown == viewB }
    }

    @Test func 失敗したタブへすぐ戻ると理由と再読み込みが出る() async throws {
        let m = Main(); defer { m.clean() }
        await m.model.open(viewA, host: host)
        let message = try #require(m.model.notice)
        // 別のタブの失敗があっても、自分の理由が出る
        await m.transport.setStatus(datURL(viewB), 500)
        await m.transport.set(datURL(viewB), "x")
        await m.model.open(viewB, host: host, newTab: true)
        await m.model.selectTab(0)
        #expect(m.model.notice == message && m.model.canRetry)
        // 自動更新は、閉じた知らせを出し直さない
        m.model.dismissNotice()
        _ = await m.model.autoRefresh()
        #expect(m.model.notice == nil)
    }

    @Test func 過去ログのタブへすぐ戻ると過去ログと出る() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set(datURL(viewA), "x")
        await m.transport.setStatus(datURL(viewA), 404)
        await m.model.open(viewA, host: host)
        try await m.show(viewB, 2, newTab: true)
        #expect(m.model.notice == nil)
        await m.model.selectTab(0)
        #expect(m.model.notice == "このスレは過去ログになりました")
    }

    @Test func 開けなかったスレのタブは取得中だけ読み込み中と出す() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewB, 2)
        await m.transport.hold(datURL(viewA))
        let task = Task { await m.model.open(viewA, host: host, newTab: true) }
        await m.transport.waitFor(datURL(viewA))
        try await m.wait { m.bar.items.map(\.title) == ["題", "読み込み中…"] }
        await m.transport.release(datURL(viewA))
        await task.value
        try await m.wait { m.bar.items.map(\.title) == ["題", "（題名なし）"] }
    }

    @Test func ログを消したスレのタブには覚えている題名を出す() async throws {
        let m = Main(); defer { m.clean() }
        try await m.show(viewA, 3)
        try await m.show(viewB, 2, newTab: true)
        await m.model.closeTab(0)
        try m.model.removeLogs()
        await m.transport.remove(datURL(viewA))
        m.now += 11
        await m.model.open(viewA, host: host, newTab: true)
        #expect(m.model.tabs.map(\.title) == ["題", "題"])
    }

    @Test func 空のタブは保存しない() async throws {
        let m = Main(); defer { m.clean() }
        for id in [viewA, viewB] { await m.model.open(id, host: host, newTab: true) }
        await m.model.selectTab(0)
        m.model.newTab()
        m.model.moveTab(from: 2, to: 0)
        m.model.flush()
        let model = AppModel(directory: m.folder, transport: DatTransport(), preferences: m.preferences,
                             version: "0.1.0", now: { Date() })
        #expect(model.tabs.map(\.id) == [viewA, viewB] && model.tabIndex == 0)
    }

    @Test func 空のタブには前のスレが混ざらず戻ると読んでいた位置になる() async throws {
        let m = Main(); defer { m.clean() }
        await m.model.open(viewC, host: host)
        try await m.show(viewA, 60)
        m.posts.openCompose()
        m.posts.closeCompose()
        m.scroll(to: try #require(m.posts.top(of: 30)) + 7)
        let before = m.gap(30)
        m.posts.openCompose()
        await m.transport.set(datURL(viewA), dat(61))
        await m.transport.hold(datURL(viewA))
        m.now += 11
        let task = Task { await m.model.refresh() }
        await m.transport.waitFor(datURL(viewA))
        m.model.newTab()
        try await m.wait { m.posts.text.string.isEmpty && !m.posts.isComposeOpen }
        await m.transport.release(datURL(viewA))
        await task.value
        let requests = await m.transport.requests.count
        // ⌘R、自動更新、書き込み、⌘[ は前のスレに効かない
        await m.model.refresh()
        _ = await m.model.autoRefresh()
        m.posts.openCompose()
        await m.model.go(-1)
        #expect(await m.transport.requests.dropFirst(requests).allSatisfy { !$0.hasSuffix(".dat") })
        #expect(m.model.thread == nil && !m.model.canGo(-1) && !m.posts.isComposeOpen && m.posts.ranges.isEmpty)
        try await m.go(tab: 0, count: 61)
        try await m.wait { abs(m.gap(30) - before) < 1 }
    }
}
