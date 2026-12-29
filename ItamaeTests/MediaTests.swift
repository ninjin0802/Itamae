import AVKit
import AppKit
import ItamaeCore
import Synchronization
import Testing
import UniformTypeIdentifiers
import WebKit
@testable import Itamae

/// 外へ接続せずに返す応答。`MediaTests` は1つずつ動かす
final class FakeMedia: URLProtocol, @unchecked Sendable {
    struct Reply {
        var status = 200
        var body = Data()
        var redirect: String?
        /// 返さずに待たせる
        var holds = false
    }

    struct Log {
        var replies: [String: Reply] = [:]
        var requests: [URLRequest] = []
        var stopped: [String] = []
    }

    static let log = Mutex(Log())

    static func reset(_ replies: [String: Reply] = [:]) { log.withLock { $0 = Log(replies: replies) } }
    static func set(_ url: String, _ reply: Reply) { log.withLock { $0.replies[url] = reply } }
    static var urls: [String] { log.withLock { $0.requests.map { $0.url!.absoluteString } } }

    static var configuration: URLSessionConfiguration {
        let configuration = MediaLoader.configuration()
        configuration.protocolClasses = [FakeMedia.self]
        // 本物の置き場所を使わず、テストの間で持ち越さない
        configuration.urlCache = nil
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let reply = Self.log.withLock { log -> Reply? in
            log.requests.append(request)
            return log.replies[url.absoluteString]
        }
        guard let reply else { return client!.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet)) }
        if reply.holds { return }
        if let redirect = reply.redirect {
            let response = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil,
                                           headerFields: ["Location": redirect])!
            client!.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: redirect)!), redirectResponse: response)
            // 従わなかったときは、3xx がそのまま応答になる
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        } else {
            let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: [:])!
            client!.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client!.urlProtocol(self, didLoad: reply.body)
        }
        client!.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        Self.log.withLock { $0.stopped.append(request.url!.absoluteString) }
    }
}

func png(_ width: Int, _ height: Int) -> Data {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for index in 0..<8 {
        context.setFillColor(NSColor(hue: CGFloat(index) / 8, saturation: 0.6, brightness: 0.9, alpha: 1).cgColor)
        context.fill(CGRect(x: index * width / 8, y: 0, width: width / 8 + 1, height: height))
    }
    return NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .png, properties: [:])!
}

private func gif(_ side: Int, _ frames: Int) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
    let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for index in 0..<frames {
        context.setFillColor(gray: CGFloat(index) / CGFloat(frames), alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    }
    CGImageDestinationFinalize(destination)
    return data as Data
}

private let known = "https://i.imgur.com/AbC1234.jpg"
private let other = "https://example.com/a.png"

private struct Weak { weak var image: CGImage? }

private func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
    _ = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    return Int(info.phys_footprint)
}

@MainActor private func screen(_ replies: [String: FakeMedia.Reply], _ bodies: [Int: String],
                               count: Int = 3) async throws -> Screen {
    FakeMedia.reset(replies)
    let s = Screen()
    s.controller.media.loader = MediaLoader(configuration: FakeMedia.configuration)
    s.controller.media.makePlayer = { _ in AVPlayer() }
    s.controller.media.loadWeb = { _, _ in }
    await s.transport.set(datURL(viewA), dat(count) { bodies[$0] ?? "本文\($0)" })
    try await s.open(viewA, count: count)
    return s
}

/// 画面に出さないウインドウには表示の周期がないので、代わりに配置を進める
@MainActor private func display(_ s: Screen) {
    s.controller.text.textLayoutManager!.textViewportLayoutController.layoutViewport()
    s.window.layoutIfNeeded()
    s.window.displayIfNeeded()
}

@MainActor private func views(_ s: Screen) -> [MediaView] {
    display(s)
    return s.controller.media.allViews.filter { $0.window != nil }.sorted {
        let a = $0.convert($0.bounds, to: s.controller.text), b = $1.convert($1.bounds, to: s.controller.text)
        return (a.minY, a.minX) < (b.minY, b.minX)
    }
}

@MainActor @Suite(.serialized) struct MediaTests {
    @Test func 本文の下に枠を置きコピーには入れない() async throws {
        let s = try await screen([:], [1: "前 \(other) <br> https://example.com/b.mp4 後", 2: "https://example.com/"])
        defer { s.clean() }
        let text = s.controller.text
        #expect(s.string.contains("前 \(other)\nhttps://example.com/b.mp4 後\n\u{FFFC} \u{FFFC}\n"))
        #expect(s.string.filter { $0 == "\u{FFFC}" }.count == 2)
        // ポップアップは、リンクの文字だけ
        let rendered = PostRenderer.render(s.model.thread!.posts,
                                           style: PostStyle(fontName: nil, fontSize: 15, lineSpacing: .standard))
        #expect(!rendered.text.string.contains("\u{FFFC}"))

        text.selectAll(nil)
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        #expect(text.writeSelection(to: pasteboard, types: [.string]))
        #expect(pasteboard.string(forType: .string) == rendered.text.string)
        // ⌘C が書く形式のどれにも、枠の記号が入らない
        #expect(text.writeSelection(to: pasteboard, types: text.writablePasteboardTypes))
        for type in pasteboard.types ?? [] {
            #expect(pasteboard.string(forType: type)?.contains("\u{FFFC}") != true, "\(type.rawValue)")
        }

        try await s.wait { views(s).count == 2 }
        let frames = views(s).map { $0.convert($0.bounds, to: text) }
        let card = try #require(s.controller.cardRect(1))
        for frame in frames {
            #expect(frame.height == 180 && frame.width <= 316 && card.contains(frame), "\(card) \(frame)")
        }
    }

    @Test(arguments: [(1100, true), (420, false)])
    func 枠は横に並べて入らなければ折り返す(width: Int, isSideBySide: Bool) async throws {
        let s = try await screen([:], [1: "\(other) https://example.com/b.png"])
        defer { s.clean() }
        s.window.setContentSize(NSSize(width: width, height: 700))
        s.controller.view.layoutSubtreeIfNeeded()
        try await s.wait { views(s).count == 2 }
        let frames = views(s).map { $0.convert($0.bounds, to: s.controller.text) }
        #expect((abs(frames[0].minY - frames[1].minY) < 1) == isSideBySide, "\(frames)")
        #expect(!frames[0].intersects(frames[1]))
    }

    @Test func よく使う場所だけ自動で読みそのほかは押してから読む() async throws {
        let image = FakeMedia.Reply(body: png(1000, 500))
        let s = try await screen([known: image, other: image], [1: known, 2: other])
        defer { s.clean() }
        try await s.wait { views(s).count == 2 && views(s)[0].picture != nil }
        #expect(FakeMedia.urls == [known])
        let asked = views(s)[1]
        #expect(asked.caption == "押して表示" && asked.accessibilityLabel() == "画像、押して表示")
        #expect(asked.accessibilityRole() == .button)

        let height = s.controller.text.frame.height, frame = asked.frame
        asked.performClick(nil)
        try await s.wait { asked.picture != nil }
        #expect(asked.accessibilityLabel() == "画像" && asked.caption == nil)
        // 読み込んでも、大きさと位置は変わらない
        #expect(s.controller.text.frame.height == height && asked.frame == frame)
        // 枠の画素に縮めて持つ
        let picture = try #require(asked.picture)
        #expect(picture.width <= Int(frame.width * 2) && picture.height <= 360)
        #expect(abs(Double(picture.width) / Double(picture.height) - 2) < 0.02)
    }

    @Test(arguments: [(Preferences.MediaDisplay.all, 2), (.none, 0)])
    func 設定で自動の範囲を変える(display: Preferences.MediaDisplay, count: Int) async throws {
        let image = FakeMedia.Reply(body: png(10, 10))
        let s = try await screen([:], [1: known, 2: other])
        defer { s.clean() }
        // 最初の自動の読み込みが終わってから、数え直す
        try await s.wait { views(s).count == 2 && views(s)[0].caption == "表示できません" }
        FakeMedia.reset([known: image, other: image])
        s.preferences.mediaDisplay = display
        try await s.wait {
            views(s).count == 2 && views(s).filter { $0.picture != nil }.count == count
                && views(s).filter { $0.caption == "押して表示" }.count == 2 - count
        }
        #expect(FakeMedia.urls.count == count)
    }

    @Test func 設定は覚えて初期値に戻せる() {
        let suite = "ItamaeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = Preferences(defaults: defaults)
        #expect(preferences.mediaDisplay == .known)
        preferences.mediaDisplay = .all
        #expect(Preferences(defaults: defaults).mediaDisplay == .all)
        preferences.reset()
        #expect(preferences.mediaDisplay == .known && Preferences(defaults: defaults).mediaDisplay == .known)
    }

    @Test func 失敗と画像でない中身は表示できませんと出しリンクは残す() async throws {
        let s = try await screen([known: .init(body: Data("<html>".utf8))], [1: known])
        defer { s.clean() }
        try await s.wait { views(s).first?.caption == "表示できません" }
        #expect(views(s)[0].accessibilityLabel() == "画像、表示できません")
        #expect(s.controller.text.textStorage!.attribute(.link, at: (s.string as NSString).range(of: known).location,
                                                          effectiveRange: nil) != nil)
    }

    @Test func 暗い外観では枠の下に書類のアイコンを描かない() async throws {
        let s = try await screen([:], [1: known])
        defer { s.clean() }
        s.window.appearance = NSAppearance(named: .darkAqua)
        try await s.wait { views(s).first?.caption == "表示できません" }
        display(s)
        let text = s.controller.text, frame = views(s)[0].convert(views(s)[0].bounds, to: s.controller.text)
        let bitmap = try #require(text.bitmapImageRepForCachingDisplay(in: frame))
        text.cacheDisplay(in: frame, to: bitmap)
        // アイコンは白いので、文字のない上寄りの点が暗いことで確かめる
        let color = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 4)?
            .usingColorSpace(.deviceRGB))
        #expect(color.brightnessComponent < 0.5, "\(color)")
    }

    @Test func 通信にはCookieもRefererも付けず大きすぎる応答と内側への転送は捨てる() async throws {
        let big = "https://example.com/big.png", moved = "https://example.com/moved.png"
        let inside = "https://example.com/inside.png", plain = "https://example.com/plain.png"
        FakeMedia.reset([
            other: .init(body: png(4, 4)), big: .init(body: Data(count: MediaLoader.limit + 1)),
            moved: .init(redirect: other), inside: .init(redirect: "https://192.168.0.1/a.png"),
            plain: .init(redirect: "http://example.com/a.png"), known: .init(status: 404, body: png(4, 4)),
        ])
        let loader = MediaLoader(configuration: FakeMedia.configuration)
        #expect(await loader.data(URL(string: other)!) != nil)
        #expect(await loader.data(URL(string: moved)!) != nil)
        #expect(await loader.resolve(URL(string: moved)!)?.absoluteString == other)
        for url in [big, inside, plain, known, "https://127.0.0.1/a.png"] {
            #expect(await loader.data(URL(string: url)!) == nil, "\(url)")
        }
        #expect(!FakeMedia.urls.contains { $0.contains("192.168") || $0.hasPrefix("http://") || $0.contains("127.0") })
        for request in FakeMedia.log.withLock({ $0.requests }) {
            #expect(request.value(forHTTPHeaderField: "Referer") == nil)
            #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        }
        let configuration = MediaLoader.configuration()
        #expect(configuration.httpCookieStorage == nil && configuration.timeoutIntervalForRequest == 20)
        #expect(configuration.urlCache?.memoryCapacity == 0 && configuration.urlCache?.diskCapacity == 100 * 1024 * 1024)
    }

    @Test func 同時に読むのは4本までで取り消すと通信も止める() async throws {
        let urls = (0..<6).map { "https://example.com/\($0).png" }
        FakeMedia.reset(Dictionary(uniqueKeysWithValues: urls.map { ($0, .init(holds: true)) }))
        let loader = MediaLoader(configuration: FakeMedia.configuration)
        let tasks = urls.map { url in Task { await loader.data(URL(string: url)!) } }
        let s = Screen(); defer { s.clean() }
        try await s.wait { FakeMedia.urls.count == 4 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(FakeMedia.urls.count == 4)
        tasks[4].cancel()
        tasks[0].cancel()
        try await s.wait { FakeMedia.urls.count == 5 && !FakeMedia.log.withLock({ $0.stopped }).isEmpty }
        // 待っている間に取り消した分は、通信しない
        #expect(!FakeMedia.urls.contains(urls[4]) && FakeMedia.urls.contains(urls[5]))
        tasks.forEach { $0.cancel() }
        for task in tasks { _ = await task.value }
    }

    @Test func 画像を押すと重ねて大きく見せEscか外側で閉じる() async throws {
        let s = try await screen([known: .init(body: png(800, 400))], [1: known])
        defer { s.clean() }
        try await s.wait { views(s).first?.picture != nil }
        views(s)[0].performClick(nil)
        let viewer = try #require(s.controller.viewer)
        await viewer.loading?.value
        #expect(viewer.superview === s.window.contentView && s.window.firstResponder === viewer)
        #expect(viewer.picture.image != nil && viewer.accessibilityLabel() == "画像")
        viewer.layoutSubtreeIfNeeded()
        func click(_ point: NSPoint) {
            viewer.mouseDown(with: NSEvent.mouseEvent(
                with: .leftMouseDown, location: viewer.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                windowNumber: s.window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        #expect(!viewer.pictureRect.isEmpty)
        click(NSPoint(x: viewer.pictureRect.midX, y: viewer.pictureRect.midY))
        #expect(s.controller.viewer === viewer)
        click(NSPoint(x: 4, y: 4))
        #expect(s.controller.viewer == nil && viewer.superview == nil)

        views(s)[0].performClick(nil)
        let again = try #require(s.controller.viewer)
        again.keyDown(with: NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber,
            context: nil, characters: "\u{1B}", charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)!)
        #expect(s.controller.viewer == nil && s.window.firstResponder === s.controller.text)
    }

    @Test func 動画は押すまで読まず同時に1つだけで画面の外へ出たら捨てる() async throws {
        let first = "https://example.com/1.mp4", second = "https://example.com/2.mp4"
        let s = try await screen([first: .init(), second: .init()], [1: first, 2: second], count: 30)
        defer { s.clean() }
        try await s.wait { views(s).count >= 2 }
        let a = views(s)[0], b = views(s)[1]
        #expect(FakeMedia.urls.isEmpty && a.player == nil && a.accessibilityLabel() == "動画、再生")

        a.performClick(nil)
        try await s.wait { a.player != nil }
        #expect(a.player?.superview === a && FakeMedia.urls == [first])
        let player = try #require(a.player)
        b.performClick(nil)
        #expect(a.player == nil && player.superview == nil && player.player == nil)
        try await s.wait { b.player != nil }

        // ツリーへ組み直しても、同じ枠で再生を続ける
        s.preferences.showsTree = true
        try await Task.sleep(for: .milliseconds(100))
        #expect(s.controller.media.playing === b && b.player != nil)
        try await s.wait { views(s).contains(b) }
        #expect(s.controller.media.playing === b && b.isDescendant(of: s.controller.text))

        s.scroll(to: 100_000)
        try await s.wait { s.controller.media.playing == nil }
        #expect(b.player == nil)
    }

    @Test func YouTubeは見出しの画像を出し押すと記録を残さない画面で再生する() async throws {
        let thumbnail = "https://i.ytimg.com/vi/abcDEF_-123/hqdefault.jpg"
        let s = try await screen([thumbnail: .init(body: png(480, 360))], [1: "https://youtu.be/abcDEF_-123"])
        defer { s.clean() }
        var requests: [URLRequest] = []
        s.controller.media.loadWeb = { requests.append($1) }
        try await s.wait { views(s).first?.picture != nil }
        let view = views(s)[0]
        #expect(view.web == nil && view.accessibilityLabel() == "YouTube の動画、再生")
        view.performClick(nil)
        view.performClick(nil)
        let web = try #require(view.web)
        #expect(!web.configuration.websiteDataStore.isPersistent)
        #expect(requests.map { $0.url?.absoluteString } == ["https://www.youtube-nocookie.com/embed/abcDEF_-123?autoplay=1"])
        #expect(requests[0].value(forHTTPHeaderField: "Referer")?.contains("soft") == false)
        s.controller.media.stop()
        #expect(view.web == nil && web.superview == nil)
    }

    @Test func 動画の再生で受けたCookieは残さず掲示板の上の動画は再生しない() async throws {
        // サンドボックスでは、このアプリの保存データに触れないメモリだけの置き場になる
        let cookies = HTTPCookieStorage.sharedCookieStorage(forGroupContainerIdentifier: "ItamaeTests.\(UUID().uuidString)")
        MediaContext.cookies = cookies
        defer { MediaContext.cookies = nil }
        for domain in [".5ch.io", ".bbspink.com", "egg.5ch.io", "video.example.com", "evil5ch.io"] {
            cookies.setCookie(HTTPCookie(properties: [.domain: domain, .path: "/", .name: "n", .value: "v",
                                                      .expires: Date().addingTimeInterval(3600)])!)
        }
        let outside = "https://video.example.com/a.mp4", inside = "https://egg.5ch.io/a.mp4"
        let s = try await screen([outside: .init(), inside: .init()], [1: outside, 2: inside])
        defer { s.clean() }
        var made: [URL] = []
        s.controller.media.makePlayer = { made.append($0); return AVPlayer() }
        let found = views(s)
        found[1].performClick(nil)
        try await s.wait { found[1].isFailed }
        #expect(made.isEmpty)
        found[0].performClick(nil)
        try await s.wait { found[0].player != nil }
        s.controller.media.stop()
        #expect(Set(cookies.cookies?.map(\.domain) ?? []) == [".5ch.io", ".bbspink.com", "egg.5ch.io"])
    }

    @Test(arguments: [(1000, 27, false), (100, 27, true)])
    func 大きい動くGIFは静止画で出す(side: Int, frames: Int, animates: Bool) async throws {
        let url = "https://i.imgur.com/AbC1234.gif"
        FakeMedia.reset([url: .init(body: gif(side, frames))])
        let viewer = MediaViewer(frame: NSRect(x: 0, y: 0, width: 600, height: 500), url: URL(string: url)!,
                                 loader: MediaLoader(configuration: FakeMedia.configuration), scale: 2)
        await viewer.loading?.value
        let image = try #require(viewer.picture.image)
        let count = (image.representations.first as? NSBitmapImageRep)?.value(forProperty: .frameCount) as? Int
        #expect((count == frames) == animates, "\(String(describing: count))")
    }

    @Test func 画像のないスレでは枠を作らない() async throws {
        let s = try await screen([:], [:], count: 100)
        defer { s.clean() }
        #expect(s.controller.media.allViews.isEmpty && !s.string.contains("\u{FFFC}"))
    }

    @Test(arguments: [false, true])
    func 画像200枚を端から端まで見ても離れた画像を捨てる(showsTree: Bool) async throws {
        let body = png(1600, 900)
        let urls = (1...200).map { "https://i.imgur.com/img\(1000 + $0).png" }
        FakeMedia.reset(Dictionary(uniqueKeysWithValues: urls.map { ($0, .init(body: body)) }))
        let s = Screen(); defer { s.clean() }
        s.preferences.showsTree = showsTree
        s.controller.media.loader = MediaLoader(configuration: FakeMedia.configuration)
        await s.transport.set(datURL(viewA), dat(200) { urls[$0 - 1] })
        try await s.open(viewA, count: 200)
        // 開いた直後に作る枠は、見えている付近だけ
        #expect(views(s).count < 20)
        let before = footprint()
        var most = 0, peak = 0, made = 0, kept = 0, y: CGFloat = 0
        var seen: [Weak] = []
        while y < s.controller.text.frame.height {
            s.scroll(to: y)
            let visible = s.controller.scroll.contentView.bounds
            // 枠の中ほどが見えているレス
            let expected = (1...200).filter { number in
                s.controller.cardRect(number).map { visible.minY...visible.maxY ~= $0.maxY - 102 } == true
            }
            try await s.wait {
                // 枠を並べ替えると遅いので、配置を進めて直接数える
                display(s)
                let shown = Set(s.controller.media.allViews.filter { $0.picture != nil && $0.window != nil }.map(\.key.post))
                return expected.allSatisfy(shown.contains)
            }
            let all = s.controller.media.allViews
            most = max(most, all.filter { $0.picture != nil }.count)
            made = max(made, all.count)
            peak = max(peak, footprint())
            for image in all.compactMap(\.picture) where !seen.contains(where: { $0.image === image }) {
                seen.append(Weak(image: image))
            }
            kept = max(kept, seen.compactMap(\.image).reduce(0) { $0 + $1.bytesPerRow * $1.height })
            // 画面1枚分ずつ送れば、すき間なく全部が一度は見える
            y += s.height
        }
        print("画像200枚: 同時に持つ画像は最大 \(most) 枚、枠は最大 \(made) 個、メモリは最大 \(peak / 1_048_576) MB（開いた直後 \(before / 1_048_576) MB）")
        #expect(Set(FakeMedia.urls).count == 200)
        // プロセス全体の増え方には並列のほかのテストの分が入るので、この画面で作った画像の残りを数える（200枚で 180 MB）
        #expect(seen.count >= 200)
        #expect(most <= 8 && kept < 100 * 1_048_576, "同時に \(most) 枚、残った画像は最大 \(kept / 1_048_576) MB")
        #expect(s.controller.media.allViews.filter { $0.picture != nil }.count <= 8)
    }

    @Test func 外への移動は押したものだけ既定のブラウザへ() async throws {
        let s = try await screen([:], [1: "https://youtu.be/abcDEF_-123"])
        defer { s.clean() }
        try await s.wait { views(s).count == 1 }
        // 見出しの画像が失敗した枠では押せないので、直接再生を始める
        let view = views(s)[0]
        s.controller.media.play(view)
        let web = try #require(view.web)
        let embed = MediaView.embed("abcDEF_-123")
        let outside = URL(string: "https://example.com/")!
        func policy(_ url: URL, _ type: WKNavigationType, main: Bool) async -> WKNavigationActionPolicy {
            await view.webView(web, decidePolicyFor: FakeAction(url, type, main: main))
        }
        #expect(await policy(embed, .other, main: true) == .allow)
        #expect(await policy(outside, .other, main: false) == .allow)
        #expect(await policy(outside, .other, main: true) == .cancel && s.opened.isEmpty)
        #expect(await policy(outside, .linkActivated, main: true) == .cancel && s.opened == [outside])
        let file = URL(string: "file:///etc/hosts")!
        #expect(await policy(file, .linkActivated, main: true) == .cancel && s.opened == [outside])
    }
}

/// WebKit は自分で作っていない操作を解放すると落ちるので、持ち続ける
private final class FakeAction: WKNavigationAction {
    @MainActor private static var kept: [WKNavigationAction] = []
    private var url = URL(string: "about:blank")!
    private var type = WKNavigationType.other
    private var main = true

    convenience init(_ url: URL, _ type: WKNavigationType, main: Bool) {
        self.init()
        self.url = url
        self.type = type
        self.main = main
        Self.kept.append(self)
    }

    override var request: URLRequest { URLRequest(url: url) }
    override var navigationType: WKNavigationType { type }
    override var targetFrame: WKFrameInfo? { FakeFrame(main: main) }
}

private final class FakeFrame: WKFrameInfo {
    @MainActor private static var kept: [WKFrameInfo] = []
    private var main = true

    convenience init(main: Bool) {
        self.init()
        self.main = main
        Self.kept.append(self)
    }

    override var isMainFrame: Bool { main }
}
