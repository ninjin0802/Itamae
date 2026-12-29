import AppKit
import ItamaeCore
import Testing
@testable import Itamae

let viewA = ThreadID(board: "soft", key: "1700000001")!
let viewB = ThreadID(board: "soft", key: "1700000002")!
let host = "egg.5ch.io"

actor DatTransport: HTTPTransport {
    private var bodies: [String: String] = [:]
    private(set) var requests: [String] = []

    /// 書き込みの応答の `X-Resnum` と、応答を返す前に起こすこと
    private var resnum = 0
    private var beforeReply: @MainActor @Sendable () async -> Void = {}

    private var statuses: [String: Int] = [:]
    private var held: Set<String> = []
    private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

    func hold(_ url: String) { held.insert(url) }
    func release(_ url: String) {
        held.remove(url)
        waiting.removeValue(forKey: url)?.resume()
    }
    func waitFor(_ url: String) async {
        while waiting[url] == nil { await Task.yield() }
    }

    func set(_ url: String, _ body: String) { bodies[url] = body }
    func setStatus(_ url: String, _ status: Int) { statuses[url] = status }
    func remove(_ url: String) { bodies[url] = nil }

    func answerPost(resnum: Int, _ beforeReply: @escaping @MainActor @Sendable () async -> Void) {
        self.resnum = resnum
        self.beforeReply = beforeReply
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!.absoluteString
        requests.append(url)
        if held.contains(url) { await withCheckedContinuation { waiting[url] = $0 } }
        var headers: [String: String] = [:]
        var reply = bodies[url]
        if request.url!.path.hasSuffix("/l1") {
            let parts = request.url!.pathComponents
            reply = """
            <form method="POST" action="/test/bbs.cgi"><input type="hidden" name="bbs" value="\(parts[3])">
            <input type="hidden" name="key" value="\(parts[4])"></form>
            """
        } else if request.httpMethod == "POST" {
            await beforeReply()
            reply = "<title>書きこみました。</title>"
            headers["X-Resnum"] = "\(resnum)"
        }
        guard let body = reply else { throw URLError(.notConnectedToInternet) }
        let response = HTTPURLResponse(url: request.url!, statusCode: statuses[url] ?? 200, httpVersion: nil,
                                       headerFields: headers)!
        return (body.data(using: .shiftJIS)!, response)
    }
}

func datURL(_ id: ThreadID, _ host: String = host) -> String { "https://\(host)/\(id.board)/dat/\(id.key).dat" }

func dat(_ count: Int, _ body: (Int) -> String = { "本文\($0) <br> 2行目 <br> 3行目" }) -> String {
    (1...count).map { "名無し<><>2026/12/29 ID:x<> \(body($0)) <>\($0 == 1 ? "題" : "")\n" }.joined()
}

@MainActor final class Screen {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let suite = "ItamaeTests.\(UUID().uuidString)"
    let transport = DatTransport()
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    let preferences: Preferences
    private(set) var model: AppModel!
    let controller: PostsViewController
    let window: NSWindow
    var opened: [URL] = []

    init(windowClass: NSWindow.Type = NSWindow.self) {
        preferences = Preferences(defaults: UserDefaults(suiteName: suite)!)
        weak var this: Screen?
        model = AppModel(directory: folder, transport: transport, preferences: preferences, version: "0.1.0",
                         now: { this?.now ?? Date() })
        controller = PostsViewController(model: model, preferences: preferences)
        window = windowClass.init(contentRect: NSRect(x: 0, y: 0, width: 600, height: 500), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = controller
        window.setContentSize(NSSize(width: 600, height: 500))
        controller.view.layoutSubtreeIfNeeded()
        this = self
        controller.openURL = { [weak self] in self?.opened.append($0) }
    }

    func clean() {
        window.contentViewController = nil
        model.flush()
        try? FileManager.default.removeItem(at: folder)
        UserDefaults().removePersistentDomain(forName: suite)
    }

    /// 開いて、本文が出るまで待つ
    func open(_ id: ThreadID, count: Int) async throws {
        await model.open(id, host: host)
        try await wait { self.model.thread?.id == id && self.controller.ranges.count == count }
    }

    var y: CGFloat { controller.scroll.contentView.bounds.minY }

    func scroll(to y: CGFloat) {
        controller.scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
        controller.scroll.reflectScrolledClipView(controller.scroll.contentView)
    }

    /// 番号の見出しが、画面の上端から何 pt の所にあるか
    func gap(_ number: Int) -> CGFloat { (controller.top(of: number) ?? .infinity) - y }

    var height: CGFloat { controller.scroll.contentView.bounds.height }
    var string: String { controller.text.string }
    var readUpTo: Int { 40 - (model.unread(ThreadSummary(id: viewA, title: "", count: 40)) ?? 40) }

    func click(_ found: String) {
        let at = (string as NSString).range(of: found).location
        _ = controller.textView(controller.text, clickedOnLink: found, at: at)
    }

    func wait(_ condition: () -> Bool) async throws {
        // `for … where` だと、成り立った後も残りの回数だけ条件を調べ続ける
        var count = 0
        while count < 500, !condition() {
            try await Task.sleep(for: .milliseconds(10))
            count += 1
        }
        #expect(condition())
    }
}

@MainActor struct PostsViewTests {
    @Test func 開いていないときは案内を出す() async throws {
        let s = Screen(); defer { s.clean() }
        try await s.wait { !s.controller.placeholder.isHidden && s.controller.scroll.isHidden }
        #expect(s.controller.placeholder.stringValue == "スレを選んでください")
    }

    @Test func 初めて開くと先頭で読んだ分があれば境目を出して止まる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(40))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 40)
        #expect(s.y == 0 && s.controller.divider == nil && !s.string.contains("ここから新着"))

        try await s.open(viewB, count: 2)
        s.model.markRead(upTo: 1)
        #expect(s.readUpTo == 0)
        try await s.open(viewA, count: 40)
        #expect(s.y == 0)

        s.model.markRead(upTo: 20)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 40)
        #expect(s.controller.divider == 21)
        #expect(s.string.components(separatedBy: "ここから新着").count == 2)
        #expect(s.gap(21) > 0 && s.gap(21) < s.height / 2)
        let line = try #require(s.string.range(of: "ここから新着"))
        #expect(s.string[line.upperBound...].hasPrefix("\n21　"))

        s.scroll(to: 0)
        s.controller.jumpToFirstUnread()
        #expect(s.gap(21) > 0 && s.gap(21) < s.height / 2)
        // 読み進めても線は動かない
        s.model.markRead(upTo: 40)
        try await Task.sleep(for: .milliseconds(50))
        #expect(s.controller.divider == 21)
    }

    @Test func 全部読んだスレを開き直すと末尾から見せる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(40))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 40)
        s.model.markRead(upTo: 40)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 40)
        #expect(s.controller.divider == nil)
        #expect(abs(s.y - (s.controller.text.frame.height - s.height)) < 1 && s.y > 0,
                "y \(s.y) 本文 \(s.controller.text.frame.height) 画面 \(s.height) 既読 \(s.readUpTo)")
    }

    @Test func 画面の高さが変わっても本文の下に余白を足さない() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(2))
        try await s.open(viewA, count: 2)
        for height: CGFloat in [800, 450] {
            s.window.setContentSize(NSSize(width: 600, height: height))
            s.controller.view.layoutSubtreeIfNeeded()
            #expect(s.controller.text.frame.height == s.height)
        }
    }

    @Test func 題名の下に区切り線を入れる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(2))
        try await s.wait { s.controller.titleLine.isHidden }
        try await s.open(viewA, count: 2)
        s.controller.view.layoutSubtreeIfNeeded()
        let line = s.controller.titleLine
        #expect(!line.isHidden && line.boxType == .separator)
        // 座標は下が原点
        // 区切り線の frame は線の前後に余白を含むので、中心で比べる
        #expect(line.frame.midY >= s.controller.scroll.frame.maxY)
    }

    @Test func 更新で増えた分は末尾に足し読んでいた位置を動かさない() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(30))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 30)
        s.model.markRead(upTo: 10)
        try await s.open(viewB, count: 2)
        try await s.open(viewA, count: 30)
        #expect(s.controller.divider == 11)

        s.scroll(to: s.controller.top(of: 25)! - 5)
        try await s.wait { s.readUpTo >= 25 }
        let read = s.readUpTo, before = s.string, gap = s.gap(25)
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 11
        await s.model.refresh()
        try await s.wait { s.controller.ranges.count == 40 }
        #expect(s.controller.divider == read + 1)
        #expect(abs(s.gap(25) - gap) < 1)
        // 線より前の本文はそのまま
        #expect(s.string.hasPrefix(String(before[..<before.range(of: "ここから新着")!.lowerBound])))
        for number in 1...40 {
            let range = s.controller.ranges[number]!
            #expect((s.string as NSString).substring(with: range).hasPrefix("\(number)　"))
        }
    }

    @Test func 開いた直後に届いた新着は境目まで動く() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(30))
        await s.transport.set(datURL(viewB), dat(2))
        try await s.open(viewA, count: 30)
        s.model.markRead(upTo: 30)
        try await s.open(viewB, count: 2)
        await s.transport.set(datURL(viewA), dat(40))
        s.now += 11
        await s.model.open(viewA, host: host)
        try await s.wait { s.controller.ranges.count == 40 }
        #expect(s.controller.divider == 31)
        #expect(s.gap(31) > 0 && s.gap(31) < s.height / 2)
    }

    @Test func 見出しが見えた最大の番号を既読にし切り替えた後は前の番号を渡さない() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(40))
        await s.transport.set(datURL(viewB), dat(2))
        s.controller.readWait = {}
        try await s.open(viewA, count: 40)
        try await s.wait { s.readUpTo > 0 }
        let first = s.controller.lastVisiblePost()!
        #expect(s.readUpTo == first && s.gap(first) < s.height && s.gap(first + 1) >= s.height - 20)

        // 見出しだけが下端に見えていれば数える
        s.scroll(to: s.controller.top(of: 20)! - s.height + 6)
        try await s.wait { s.readUpTo == 20 }

        s.scroll(to: s.controller.top(of: 35)!)
        await s.model.open(viewB, host: host)
        // 切り替え先の既読が付いた時点では、前のスレの予定は済んでいる
        try await s.wait { s.model.unread(ThreadSummary(id: viewB, title: "", count: 2)) == 0 }
        #expect(s.readUpTo == 20)
    }

    @Test func 見えていない間は既読を進めず見えたら数える() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(40))
        var visible = false
        s.controller.isWindowVisible = { visible }
        s.controller.readWait = {}
        try await s.open(viewA, count: 40)
        await s.controller.readTask?.value
        #expect(s.readUpTo == 0)
        visible = true
        s.controller.scheduleRead()
        try await s.wait { s.readUpTo > 0 }
    }

    @Test func 字体を変えても画面の先頭のレスを保つ() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(40))
        try await s.open(viewA, count: 40)
        s.scroll(to: s.controller.top(of: 20)!)
        let size = s.controller.text.frame.height
        s.preferences.fontSize = 22
        try await s.wait { s.controller.text.frame.height > size }
        #expect(abs(s.gap(20)) < 1)
        s.preferences.lineSpacing = .narrow
        try await Task.sleep(for: .milliseconds(50))
        #expect(abs(s.gap(20)) < 1)
    }

    @Test func 選んだレスの参照先を5件まで出し存在しない番号では出さない() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(12) {
            [10: "&gt;&gt;99", 11: "&gt;&gt;1-100", 12: "&gt;&gt;3"][$0] ?? "本文\($0)"
        })
        try await s.open(viewA, count: 12)
        s.controller.select(post: 10)
        #expect(s.controller.selectedPost == 10)
        s.controller.showReferences()
        #expect(s.controller.popover == nil)

        s.controller.select(post: 11)
        s.controller.showReferences()
        let popover = try #require(s.controller.popover)
        #expect(popover.label.stringValue.contains("本文5") && !popover.label.stringValue.contains("本文6"))
        #expect(popover.more.stringValue == "ほか 7 件" && !popover.more.isHidden)
        #expect(popover.frame.height <= s.controller.scroll.frame.height * 0.6 + 1)

        s.controller.select(post: 12)
        s.controller.showReferences()
        #expect(s.controller.popover?.label.stringValue.contains("本文3") == true)
        #expect(s.controller.popover?.more.isHidden == true)
        s.controller.closePopover()
        #expect(s.controller.popover == nil)
    }

    @Test func アンカーに重ねると元の行を隠さずに出し離れると閉じる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(30) { $0 == 2 || $0 == 30 ? "&gt;&gt;1" : "本文\($0)" })
        try await s.open(viewA, count: 30)
        let text = s.controller.text

        for scroll in [false, true] {
            // 2回目は画面の下端のアンカー
            if scroll { s.scroll(to: text.frame.height - s.height) }
            let range = (s.string as NSString).range(of: ">>1", options: scroll ? .backwards : [])
            let rect = try #require(s.controller.rects(range).first)
            s.controller.hover(at: NSPoint(x: rect.midX, y: rect.midY))
            let popover = try #require(s.controller.popover)
            let line = s.controller.view.convert(rect, from: text)
            #expect(!popover.frame.intersects(line))
            #expect(s.controller.view.bounds.contains(popover.frame))
            #expect(scroll ? popover.frame.minY > line.minY : popover.frame.minY < line.minY)
            s.controller.hover(at: NSPoint(x: rect.maxX + 100, y: rect.midY))
            #expect(s.controller.popover == nil)
            s.controller.hover(at: NSPoint(x: rect.midX, y: rect.midY))
            s.scroll(to: s.y - 10)
            #expect(s.controller.popover == nil)
        }
    }

    @Test func アンカーはそのレスへ動きリンクはhttpだけ開きスレはアプリで開く() async throws {
        let s = Screen(); defer { s.clean() }
        let other = "https://old.5ch.io/test/read.cgi/soft/\(viewB.key)/"
        await s.transport.set(datURL(viewA), dat(30) {
            $0 == 1 ? "&gt;&gt;20 https://example.com/x \(other)" : "本文\($0)"
        })
        await s.transport.set(datURL(viewB, "old.5ch.io"), dat(2))
        try await s.open(viewA, count: 30)
        s.click(">>20")
        #expect(s.gap(20) > 0 && s.gap(20) < 20)
        s.click("https://example.com/x")
        #expect(s.opened.map(\.absoluteString) == ["https://example.com/x"])
        s.click(other)
        try await s.wait { s.model.thread?.id == viewB && s.controller.ranges.count == 2 }
        #expect(await s.transport.requests.last == datURL(viewB, "old.5ch.io"))
    }

    @Test func コピーは見たままの文字になりEscでポップアップを閉じる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(2) { $0 == 2 ? "&gt;&gt;1 https://example.com/x" : "本文" })
        try await s.open(viewA, count: 2)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        s.controller.text.selectAll(nil)
        #expect(s.controller.text.writeSelection(to: pasteboard, types: s.controller.text.writablePasteboardTypes))
        #expect(pasteboard.string(forType: .string) == s.string)
        #expect(s.string.contains(">>1 https://example.com/x"))
        #expect(pasteboard.data(forType: .rtf) == nil)

        s.controller.select(post: 2)
        s.controller.showReferences()
        #expect(s.controller.popover != nil)
        let escape = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber,
            context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        NSApp.sendEvent(escape)
        #expect(s.controller.popover == nil)
    }

    @Test func VoiceOverでレスの間を移れる() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(3))
        try await s.open(viewA, count: 3)
        #expect(s.controller.text.accessibilityCustomRotors().map(\.label) == ["レス"])
        let rotor = s.controller.text.accessibilityCustomRotors()[0]
        let search = NSAccessibilityCustomRotor.SearchParameters()
        search.searchDirection = .next
        let first = try #require(s.controller.rotor(rotor, resultFor: search))
        #expect(first.targetRange == s.controller.ranges[1])
        #expect(first.customLabel == "1　名無し　2026/12/29　ID:x")
        search.currentItem = first
        let second = try #require(s.controller.rotor(rotor, resultFor: search))
        #expect(second.targetRange == s.controller.ranges[2])
        search.currentItem = second
        search.searchDirection = .previous
        #expect(s.controller.rotor(rotor, resultFor: search)?.targetRange == s.controller.ranges[1])
    }
}
