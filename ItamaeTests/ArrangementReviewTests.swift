import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private typealias Position = Preferences.ThreadListPosition
private let positions: [Position] = [.left, .top, .right, .bottom]

private extension Main {
    var window: NSWindow { controller.window! }
    var outer: NSSplitViewController { window.contentViewController as! NSSplitViewController }
    var content: ContentSplitViewController { outer.splitViewItems[1].viewController as! ContentSplitViewController }
    var search: NSSearchField { window.toolbar!.items.compactMap { $0 as? NSSearchToolbarItem }.first!.searchField }

    func arrange(_ position: Position) async throws {
        preferences.threadListPosition = position
        try await wait { content.position == position }
        window.layoutIfNeeded()
    }

    func width(_ controller: NSViewController) -> CGFloat { controller.view.frame.width }
    func height(_ controller: NSViewController) -> CGFloat { controller.view.frame.height }

    var widths: String {
        "window=\(window.frame) content=\(window.contentView!.frame.width) min=\(window.contentMinSize) side=\(side)\(outer.splitViewItems[0].isCollapsed ? "(隠)" : "") threads=\(width(controller.threadList)) posts=\(width(posts))"
    }
}

@MainActor private final class FocusLog {
    var stage = "", lost = ""
    func record(_ route: String) {
        lost += "\n[\(stage)] \(route)\n" + Thread.callStackSymbols.joined(separator: "\n")
    }
}

/// macOS 26 の CI で2回、入力先が外れた。手元では再現しないので、次に外れたら段階と呼び出し元を残す
@MainActor private func 入力中に並べ方を変える(marked: Bool, pairs: [(Position, Position)]) async throws {
    let m = Main(); defer { m.clean() }
    m.window.setContentSize(NSSize(width: 1400, height: 720))
    let log = FocusLog()
    let watch = m.window.observe(\.firstResponder, options: [.old, .new]) { _, change in
        MainActor.assumeIsolated {
            if change.oldValue is NSTextView, !(change.newValue is NSTextView) { log.record("firstResponder") }
        }
    }
    defer { watch.invalidate() }
    // AppKit が KVO を知らせずに入力先を外しても、編集の終わりは届く
    let ended = NotificationCenter.default.addObserver(forName: NSControl.textDidEndEditingNotification,
                                                       object: m.search, queue: nil) { _ in
        MainActor.assumeIsolated { log.record("textDidEndEditing") }
    }
    defer { NotificationCenter.default.removeObserver(ended) }
    for (from, to) in pairs {
        try await m.arrange(from)
        log.stage = "入力の前"
        log.lost = ""
        var state: String {
            "\(from)→\(to) \(log.stage) responder=\(String(describing: m.window.firstResponder.map { type(of: $0) })) editor=\(m.search.currentEditor() != nil) 欄が窓にある=\(m.search.window === m.window)\(log.lost)"
        }
        m.controller.searchThreads(nil)
        #expect(m.window.firstResponder === m.search.currentEditor(), "\(state)")
        let editor = try #require(m.search.currentEditor() as? NSTextView, "\(state)")
        func focused() -> Bool { m.search.currentEditor() === editor && m.window.firstResponder === editor }
        editor.selectAll(nil)
        editor.insertText("すれ", replacementRange: editor.selectedRange())
        #expect(focused(), "\(state)")
        log.stage = "待っている間"
        // 変換を始めると、まだ届いていない絞り込みは取り消される
        try await m.wait { m.model.filter == "すれ" }
        #expect(focused(), "\(state)")
        log.stage = "並べ替えの前"
        if marked {
            editor.setMarkedText("へんかん", selectedRange: NSRange(location: 4, length: 0),
                                 replacementRange: NSRange(location: NSNotFound, length: 0))
        } else {
            editor.setSelectedRange(NSRange(location: 1, length: 1))
        }
        let text = editor.string, selected = editor.selectedRange(), filter = m.model.filter
        #expect(focused(), "\(state)")
        log.stage = "並べ替えの間"
        try await m.arrange(to)
        let now = m.search.currentEditor() as? NSTextView
        let kept = now != nil && m.window.firstResponder === now
        #expect(kept && now?.string == text && now?.selectedRange() == selected
                && now?.hasMarkedText() == marked && m.model.filter == filter,
                "kept=\(kept) \(String(describing: now?.string)) \(String(describing: now?.selectedRange())) filter=\(m.model.filter) \(state)")
    }
}

extension ToolbarTests {
    @Test(arguments: [false, true], [Preferences.ThreadListPosition.left, .right])
    func 狭い窓で上下から左右にすると幅を広げる(hidden: Bool, position: Preferences.ThreadListPosition) async throws {
        let m = Main(); defer { m.clean() }
        let visible = try #require(NSScreen.main).visibleFrame
        try await m.arrange(.top)
        m.outer.splitViewItems[0].isCollapsed = hidden
        m.window.setContentSize(NSSize(width: 550, height: 600))
        // 出していないので、画面の右の端に置いても利用者には見えない
        m.window.setFrameOrigin(NSPoint(x: visible.maxX - 560, y: visible.minY))
        m.window.layoutIfNeeded()
        try await m.arrange(position)
        func fits(_ label: String) {
            #expect(m.width(m.controller.threadList) >= 260 && m.width(m.posts) >= 380, "\(label) \(m.widths)")
            #expect(m.window.frame.minX >= visible.minX && m.window.frame.maxX <= visible.maxX, "\(label) \(m.window.frame)")
        }
        fits("切り替え")
        if hidden {
            #expect(m.window.contentView!.frame.width < 810, "\(m.widths)")
            m.controller.focusBoards(nil)
            m.window.layoutIfNeeded()
            // 窓をずらすのは、広がった後の1拍後
            try await m.wait { m.window.frame.maxX <= visible.maxX }
            fits("出した後")
            #expect(m.sideColumn >= 170, "\(m.widths)")
        }
        try await m.arrange(.top)
        #expect(m.window.contentMinSize.width == 0, "\(m.window.contentMinSize)")
    }

    // 開閉の動きの間はライブリサイズになるので、動きの付く開閉で確かめる
    @Test(arguments: [CGFloat(0), 400])
    func 板一覧を開閉しても読んでいる位置が変わらない(start: CGFloat) async throws {
        let m = Main(); defer { m.clean() }
        m.window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        m.window.orderBack(nil)
        defer { m.window.orderOut(nil) }
        try await m.open(200)
        m.window.layoutIfNeeded()
        m.scroll(to: start)
        let number = try #require(m.posts.order.last { m.posts.top(of: $0)! <= start + 40 })
        let gap = m.posts.top(of: number)! - m.y
        for _ in 0..<2 {
            let width = m.width(m.posts), hidden = m.outer.splitViewItems[0].isCollapsed
            m.controller.toggleBoards(nil)
            // 位置は動きの終わりに戻るので、ライブリサイズが終わるまで待つ
            try await m.wait {
                m.outer.splitViewItems[0].isCollapsed != hidden && abs(m.width(m.posts) - width) > 100
                    && !m.posts.text.inLiveResize
            }
            #expect(start == 0 ? m.y == 0 : abs(m.posts.top(of: number)! - m.y - gap) < 1,
                    "hidden=\(!hidden) y=\(m.y) gap=\(m.posts.top(of: number)! - m.y) before=\(gap) \(m.widths)")
        }
    }

    // 動きの長さに頼らないように、始まりと終わりの知らせを直接送る
    @Test(arguments: ["scroll", "end", "thread"])
    func ライブリサイズの間に動いたら前の位置へ戻さない(move: String) async throws {
        let m = Main(); defer { m.clean() }
        try await m.open(200)
        m.window.layoutIfNeeded()
        m.scroll(to: 400)
        m.posts.text.viewWillStartLiveResize()
        switch move {
        case "scroll":
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: m.posts.scroll)
            m.scroll(to: 900)
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: m.posts.scroll)
        case "end":
            m.posts.text.moveToEndOfDocument(nil)
        default:
            await m.transport.set(datURL(viewB), dat(100))
            await m.model.open(viewB, host: host)
            try await m.wait { m.posts.ranges.count == 100 }
        }
        let y = m.y
        #expect(abs(y - 400) > 100)
        m.posts.text.viewDidEndLiveResize()
        #expect(abs(m.y - y) < 1, "\(move) \(m.y) \(y)")
    }

    // 利用者が Mac を使っているので実際には全画面にせず、前後の知らせだけを送る
    @Test func 全画面の間と出入りの途中は窓を動かさない() throws {
        let m = Main(); defer { m.clean() }
        let visible = try #require(NSScreen.main).visibleFrame
        let note = Notification(name: NSWindow.didResizeNotification, object: m.window)
        // 窓が画面より広いと、寄せても右の端が収まらない
        m.window.setContentSize(NSSize(width: visible.width - 100, height: m.window.contentView!.frame.height))
        m.window.layoutIfNeeded()
        try #require(m.window.frame.width <= visible.width, "\(m.window.frame) \(visible)")
        m.window.setFrameOrigin(NSPoint(x: visible.maxX - 100, y: visible.minY))
        let outside = m.window.frame
        m.controller.windowWillEnterFullScreen(note)
        m.controller.windowDidResize(note)
        #expect(m.window.frame == outside)
        m.controller.windowDidExitFullScreen(note)
        m.controller.windowDidResize(note)
        #expect(m.window.frame.maxX <= visible.maxX)
    }

    // 畳まれた欄が隠れたまま入力先になると、ほかの view が隠れたときに AppKit が入力先を外す
    @Test func 検索欄に入った直後にほかの表示が隠れても入力先は外れない() async throws {
        let m = Main(); defer { m.clean() }
        m.window.setContentSize(NSSize(width: 1400, height: 720))
        m.window.layoutIfNeeded()
        try await m.wait { m.posts.scroll.isHidden }
        try #require(m.search.isHidden, "左の並びでは欄は畳まれている")
        m.controller.searchThreads(nil)
        let editor = try #require(m.search.currentEditor())
        #expect(!m.search.isHidden)
        m.posts.placeholder.isHidden = true
        #expect(m.window.firstResponder === editor && m.search.currentEditor() === editor,
                "\(String(describing: m.window.firstResponder))")
    }

    @Test(arguments: [false, true]) func 検索欄に入力中に並べ方を変えても入力先と変換中の文字を保つ(marked: Bool) async throws {
        try await 入力中に並べ方を変える(marked: marked, pairs: positions.flatMap { from in
            positions.filter { $0 != from }.map { (from, $0) }
        })
    }

    @Test(arguments: [(Preferences.ThreadListPosition.bottom, Preferences.ThreadListPosition.top), (.top, .bottom)])
    func 上に来る列はツールバーの下に最小の高さを残す(from: Preferences.ThreadListPosition, to: Preferences.ThreadListPosition) async throws {
        let m = Main(); defer { m.clean() }
        let defaults = UserDefaults(suiteName: m.suite)!
        try await m.arrange(from)
        // from が下ならスレ一覧を、上ならレスを最小にする。setPosition は最小を守らないので、残りを計算する
        let split = m.content.splitView
        split.setPosition(split.bounds.height - split.dividerThickness - (from == .bottom ? 140 : 300), ofDividerAt: 0)
        m.window.layoutIfNeeded()
        var log = "from=\(from) threads=\(m.height(m.controller.threadList)) posts=\(m.height(m.posts)) saved=\(defaults.double(forKey: "ThreadListHeight"))"
        var saved: [Double] = []
        for _ in 0..<3 {
            for position in [to, from] {
                try await m.arrange(position)
                let top = position == .top ? m.controller.threadList : m.posts as NSViewController
                let inset = top.view.safeAreaInsets.top
                log += "\n  \(position) threads=\(m.height(m.controller.threadList)) posts=\(m.height(m.posts)) inset=\(inset) saved=\(defaults.double(forKey: "ThreadListHeight"))"
                saved.append(defaults.double(forKey: "ThreadListHeight"))
                let threadsMin: CGFloat = position == .top ? 140 + 52 : 140
                let postsMin: CGFloat = position == .bottom ? 300 + 52 : 300
                #expect(m.height(m.controller.threadList) >= threadsMin && m.height(m.posts) >= postsMin, "\(log)")
            }
        }
        #expect(Set(saved.dropFirst(2)).count == 1, "\(saved)")
    }

    @Test(arguments: [CGFloat(150), 192, 260, 330])
    func 上下の往復で覚えた高さは増えも減りもしない(height: CGFloat) async throws {
        let m = Main(); defer { m.clean() }
        let defaults = UserDefaults(suiteName: m.suite)!
        for from in [Preferences.ThreadListPosition.bottom, .top] {
            try await m.arrange(from)
            let split = m.content.splitView
            // 下の列の大きさは、仕切りの位置からは引き算になる
            split.setPosition(from == .top ? height - (m.height(m.controller.threadList) - split.arrangedSubviews[0].frame.height)
                              : split.bounds.height - split.dividerThickness - height, ofDividerAt: 0)
            m.window.layoutIfNeeded()
            let saved = defaults.double(forKey: "ThreadListHeight"), shown = m.height(m.controller.threadList)
            for _ in 0..<3 {
                try await m.arrange(from == .top ? .bottom : .top)
                try await m.arrange(from)
                #expect(defaults.double(forKey: "ThreadListHeight") == saved && m.height(m.controller.threadList) == shown,
                        "\(from) \(defaults.double(forKey: "ThreadListHeight")) \(saved) \(m.height(m.controller.threadList)) \(shown)")
            }
        }
    }

    @Test(arguments: [(230.0, 340.0), (0.0, 340.0)])
    func 前の版で隠していた板一覧は隠したままにする(side: Double, threads: Double) {
        let m = Main(); defer { m.clean() }
        UserDefaults.standard.set(["0.000000, 0.000000, \(side), 720.000000, YES, NO",
                                   "0.000000, 0.000000, \(threads), 720.000000, NO, NO",
                                   "341.000000, 0.000000, 799.000000, 720.000000, NO, NO"],
                                  forKey: "NSSplitView Subview Frames MainSplit")
        let old = Main(keepsLayout: true); defer { old.clean() }
        old.window.layoutIfNeeded()
        #expect(old.outer.splitViewItems[0].isCollapsed, "\(old.widths)")
        #expect(abs(old.width(old.controller.threadList) - threads) < 1, "\(old.widths)")
        old.controller.focusBoards(nil)
        old.window.layoutIfNeeded()
        #expect(old.sideColumn >= 170 && (side < 170 || abs(old.sideColumn - side) < 1),
                "\(old.widths)")
    }
}
