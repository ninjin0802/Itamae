import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private extension Main {
    var window: NSWindow { controller.window! }

    func entry(_ menu: String, _ title: String) throws -> NSMenuItem {
        try #require(NSApp.mainMenu?.item(withTitle: menu)?.submenu?.item(withTitle: title))
    }

    /// メニューの項目を、ウインドウコントローラーに向けて選ぶ
    func choose(_ title: String, in menu: String = "移動") throws {
        let item = try entry(menu, title)
        NSApp.sendAction(try #require(item.action), to: controller, from: item)
    }

    /// 本文の先頭と末尾は、入力欄では標準の動きになるように、今いる所から順に渡す
    func chooseFromResponder(_ title: String) throws {
        let item = try entry("移動", title)
        #expect(try #require(window.firstResponder).tryToPerform(try #require(item.action), with: item))
    }

    func isEnabled(_ title: String, in menu: String = "移動") throws -> Bool {
        controller.validateMenuItem(try entry(menu, title))
    }

    func press(_ characters: String, code: UInt16, _ flags: NSEvent.ModifierFlags = []) throws {
        window.sendEvent(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)))
    }

    func j() throws { try press("j", code: 38) }
    func k() throws { try press("k", code: 40) }
    func n() throws { try press("n", code: 45) }
    func space(_ flags: NSEvent.ModifierFlags = []) throws { try press(" ", code: 49, flags) }
    func enter() throws { try press("\r", code: 36) }

    func focusPosts() { #expect(window.makeFirstResponder(posts.text)) }
}

private let upArrow = String(UnicodeScalar(UInt16(NSUpArrowFunctionKey))!)
private let downArrow = String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)

// キーに反応する項目。AppKit は音声入力と絵文字に、見えている項目と同じ中身の隠れた控えを足すので数えない
private func keyItems(_ menu: NSMenu) -> [NSMenuItem] {
    menu.items.filter { item in
        !item.isHidden || item.allowsKeyEquivalentWhenHidden && !menu.items.contains {
            !$0.isHidden && $0.title == item.title && $0.action == item.action && $0.target === item.target
                && $0.keyEquivalent == item.keyEquivalent && $0.keyEquivalentModifierMask == item.keyEquivalentModifierMask
        }
    }
}

extension ToolbarTests {
    @Test func 見えている項目と同じ中身の隠れた控えだけを重なりから除く() {
        final class Target: NSObject {}
        let target = Target()
        func item(_ action: String, hidden: Bool, target: AnyObject) -> NSMenuItem {
            let item = NSMenuItem(title: "控え", action: Selector((action)), keyEquivalent: "e")
            item.target = target
            item.isHidden = hidden
            item.allowsKeyEquivalentWhenHidden = hidden
            return item
        }
        func count(_ second: NSMenuItem) -> Int {
            let menu = NSMenu()
            menu.items = [item("a:", hidden: false, target: target), second]
            return keyItems(menu).count
        }
        #expect(count(item("a:", hidden: true, target: target)) == 1)
        #expect(count(item("b:", hidden: true, target: target)) == 2)
        #expect(count(item("a:", hidden: true, target: Target())) == 2)
        #expect(count(item("a:", hidden: false, target: target)) == 2)
    }

    @Test func 仕様のコマンドキーはすべてメニューにあり重ならない() throws {
        let m = Main(); defer { m.clean() }
        let items = try #require(NSApp.mainMenu).items.flatMap { $0.submenu.map(keyItems) ?? [] }
        let keys = items.filter { !$0.keyEquivalent.isEmpty }.map { item in
            var flags = item.keyEquivalentModifierMask
            if item.keyEquivalent != item.keyEquivalent.lowercased() { flags.insert(.shift) }
            var name = ""
            for (flag, mark) in [(.function, "fn"), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧")]
                as [(NSEvent.ModifierFlags, String)] where flags.contains(flag) { name += mark }
            // 編集メニューには、AppKit が音声入力などを足す
            #expect(!flags.isDisjoint(with: [.command, .control, .function]), "単独のキーは入力欄より先に取られる: \(item.title)")
            return name + (flags.contains(.command) ? "⌘" : "") + item.keyEquivalent.lowercased()
        }
        let dup = zip(items.filter { !$0.keyEquivalent.isEmpty }, keys)
            .filter { pair in keys.filter { $0 == pair.1 }.count > 1 }
            .map { "\($0.1) \($0.0.menu?.title ?? "?")/\($0.0.title) \($0.0.action.map { "\($0)" } ?? "-") hidden=\($0.0.isHidden) alt=\($0.0.isAlternate)" }
        #expect(Set(keys).count == keys.count, "\(dup)")
        let spec = ["⌘1", "⌘2", "⌘3", "⌘[", "⌘]", "⌘" + upArrow, "⌘" + downArrow, "⌘r", "⌘n", "⌘\r", "⇧⌘n", "⌘d",
                    "⇧⌘t", "⌘t", "⌃\t", "⌃⇧\u{19}", "⇧⌘r", "⇧⌘l", "⌥⌘f", "⌥⌘b", "⌘f", "⌘g", "⇧⌘g", "⇧⌘f",
                    "⌃⌘s", "⌘c", "⌘a", "⌘,", "⌘w", "⌘q"]
        #expect(Set(spec).subtracting(keys).isEmpty, "\(Set(spec).subtracting(keys))")
    }

    @Test func コマンドと数字で板一覧とスレ一覧とレスへ移る() async throws {
        let m = Main(); defer { m.clean() }
        #expect(try !m.isEnabled("レスへ"))
        try m.choose("板一覧へ")
        #expect(m.window.firstResponder === m.controller.sidebar.outline)
        try m.choose("スレ一覧へ")
        #expect(m.window.firstResponder === m.controller.threadList.table)
        try await m.open(3)
        #expect(try m.isEnabled("レスへ"))
        try m.choose("レスへ")
        #expect(m.window.firstResponder === m.posts.text)
    }

    @Test func JとKは次と前のレスを選びリターンで参照先を出す() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set(datURL(viewA), dat(60) { $0 == 2 ? "&gt;&gt;1" : "本文\($0)" })
        await m.model.open(viewA, host: host)
        try await m.wait { m.posts.ranges.count == 60 }
        #expect(m.window.makeFirstResponder(m.controller.threadList.table))
        try m.j()
        #expect(m.posts.selectedPost == 1 && m.window.firstResponder === m.posts.text)
        try m.j()
        #expect(m.posts.selectedPost == 2)
        try m.enter()
        #expect(m.posts.popover != nil)
        m.posts.closePopover()
        try m.k()
        #expect(m.posts.selectedPost == 1)
        try m.k()
        #expect(m.posts.selectedPost == 1)
        // 画面の外に置いてきた選択には戻らない
        m.scroll(to: m.bottom)
        try m.j()
        #expect(try #require(m.posts.selectedPost) > 40 && abs(m.y - m.bottom) < 1)
        // メニューからも同じ
        let before = try #require(m.posts.selectedPost)
        try m.choose("次のレス（J）")
        #expect(m.posts.selectedPost == before + 1)
        try m.choose("前のレス（K）")
        #expect(m.posts.selectedPost == before)
    }

    @Test func ツリーではJとKが表示の順に移る() async throws {
        let m = Main(); defer { m.clean() }
        m.preferences.showsTree = true
        await m.transport.set(datURL(viewA), dat(5) { $0 == 5 ? "&gt;&gt;1" : "本文\($0)" })
        await m.model.open(viewA, host: host)
        try await m.wait { m.posts.ranges.count == 5 }
        m.focusPosts()
        var selected: [Int] = []
        for _ in 0..<3 {
            try m.j()
            selected.append(m.posts.selectedPost ?? 0)
        }
        try m.k()
        #expect(selected == [1, 5, 2] && m.posts.selectedPost == 5, "\(selected)")
    }

    @Test func スペースは1画面分動きNは新着へ飛びコマンドと矢印は先頭と末尾へ() async throws {
        let m = Main(); defer { m.clean() }
        #expect(try !m.isEnabled("末尾へ") && !m.isEnabled("最初の新着レス（N）"))
        try await m.open(60)
        m.focusPosts()
        #expect(try m.isEnabled("末尾へ") && !m.isEnabled("最初の新着レス（N）"))
        let page = m.posts.scroll.contentView.bounds.height
        try m.space()
        #expect(m.y > page * 0.8 && m.y <= page, "\(m.y) \(page)")
        try m.space(.shift)
        #expect(m.y == 0)
        try m.chooseFromResponder("末尾へ")
        #expect(abs(m.y - m.bottom) < 1, "\(m.y) \(m.bottom)")
        try m.chooseFromResponder("先頭へ")
        #expect(m.y == 0)
        // 一覧にいても同じ
        #expect(m.window.makeFirstResponder(m.controller.threadList.table))
        try m.chooseFromResponder("末尾へ")
        #expect(abs(m.y - m.bottom) < 1)
        try m.chooseFromResponder("先頭へ")
        #expect(m.y == 0)
        try m.space()
        #expect(m.y > 0)

        m.model.markRead(upTo: 20)
        try await m.arrive(70)
        #expect(try m.isEnabled("最初の新着レス（N）"))
        m.scroll(to: 0)
        try m.n()
        #expect(m.y > 0 && m.posts.top(of: 21).map { $0 - m.y < 100 && $0 > m.y } == true)
    }

    @Test func 上や別のレスへ移るキーは自動スクロールを切り下へ移るキーは切らない() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(60)
        m.model.markRead(upTo: 20)
        try await m.arrive(70)
        m.focusPosts()
        func follow() {
            m.posts.follow()
            #expect(m.posts.isFollowing)
        }
        follow()
        try m.chooseFromResponder("末尾へ")
        try m.space()
        #expect(m.posts.isFollowing)
        for (name, key) in [("J", m.j), ("K", m.k), ("N", m.n), ("⇧Space", { try m.space(.shift) }),
                            ("⌘↑", { try m.chooseFromResponder("先頭へ") })] {
            follow()
            try key()
            #expect(!m.posts.isFollowing, "\(name)")
        }
    }

    @Test func 入力欄と変換中は単独キーが文字になる() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(60)
        m.posts.openCompose()
        let body = m.posts.composer.body
        #expect(m.window.firstResponder === body)
        try m.j(); try m.k(); try m.n(); try m.space()
        #expect(body.string == "jkn " && m.posts.selectedPost == nil && m.y == 0, "\(body.string)")
        body.setMarkedText("に", selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        try m.j(); try m.space()
        #expect(m.posts.selectedPost == nil && m.y == 0)
        m.posts.closeCompose()

        try m.choose("スレ名で絞り込む", in: "編集")
        let editor = try #require(m.window.firstResponder as? NSTextView)
        #expect(editor.isFieldEditor && editor.delegate is NSSearchField)
        try m.j(); try m.space()
        #expect(editor.string == "j " && m.posts.selectedPost == nil && m.y == 0, "\(editor.string)")
    }

    @Test func Rは画面にある選んだレスに返信し入力欄では文字になる() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(60)
        m.focusPosts()
        let title = "選んだレスに返信（R）"
        func r() throws { try m.press("r", code: 15) }
        try r()
        #expect(try !m.posts.isComposeOpen && !m.isEnabled(title))
        m.posts.select(post: 2)
        #expect(try m.isEnabled(title))
        m.scroll(to: m.bottom)
        try r()
        #expect(try !m.posts.isComposeOpen && !m.isEnabled(title))
        m.scroll(to: 0)
        try r()
        let body = m.posts.composer.body
        #expect(m.window.firstResponder === body && body.string == ">>2\n", "\(body.string)")
        try r()
        #expect(body.string == ">>2\nr")
        m.posts.closeCompose()
        #expect(m.window.makeFirstResponder(m.controller.threadList.table))
        try m.choose(title)
        #expect(body.string == ">>2\nr\n>>2\n", "\(body.string)")
    }

    @Test func 板一覧のスペースは分類の開閉のまま() async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(60)
        #expect(m.window.makeFirstResponder(m.controller.sidebar.outline))
        try m.space()
        #expect(m.y == 0)
    }

    @Test func コマンドと角かっこで開いたスレの履歴を戻り進む() async throws {
        let m = Main(); defer { m.clean() }
        let viewC = ThreadID(board: "soft", key: "1700000003")!
        for id in [viewA, viewB, viewC] { await m.transport.set(datURL(id), dat(2)) }
        func open(_ id: ThreadID) async { await m.model.open(id, host: host) }
        func go(_ title: String, to id: ThreadID) async throws {
            try m.choose(title)
            try await m.wait { m.model.thread?.id == id }
        }
        await open(viewA)
        #expect(try !m.isEnabled("前のスレ") && !m.isEnabled("次のスレ"))
        await open(viewB)
        await open(viewB)
        #expect(try m.isEnabled("前のスレ") && !m.isEnabled("次のスレ"))
        try await go("前のスレ", to: viewA)
        #expect(try !m.isEnabled("前のスレ") && m.isEnabled("次のスレ"))
        try await go("次のスレ", to: viewB)
        try await go("前のスレ", to: viewA)
        await open(viewC)
        #expect(try !m.isEnabled("次のスレ"))
        try await go("前のスレ", to: viewA)
        try await go("次のスレ", to: viewC)
    }

    @Test func コマンドRは今いる一覧かスレを更新する() async throws {
        let m = Main(); defer { m.clean() }
        let list = "https://\(host)/soft/subject.txt"
        await m.transport.set(list, "1700000001.dat<>題 (2)\n")
        await m.model.select(.board(Board(name: "板", host: host, directory: "soft")))
        try await m.open(2)
        func count(_ url: String) async -> Int { await m.transport.requests.filter { $0 == url }.count }
        func refresh(expecting url: String) async throws {
            let before = await count(url)
            m.now += 11
            try m.choose("更新", in: "表示")
            for _ in 0..<500 {
                if await count(url) > before { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(await count(url) == before + 1)
        }
        m.focusPosts()
        try await refresh(expecting: datURL(viewA))
        #expect(m.window.makeFirstResponder(m.controller.threadList.table))
        try await refresh(expecting: list)
    }
}
