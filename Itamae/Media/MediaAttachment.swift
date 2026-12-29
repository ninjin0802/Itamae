import AVKit
import AppKit
import ItamaeCore
import WebKit

extension NSAttributedString.Key {
    /// 枠だけを置いた段落。コピーでは飛ばす
    static let postMedia = NSAttributedString.Key("itamaeMedia")
}

/// 1つのレスの列で、枠が共有するもの
@MainActor final class MediaContext {
    /// 動画の仕組み（AVPlayer）が使う置き場。テストでは利用者のものに触れないよう、nil のまま
    static var cookies: HTTPCookieStorage?

    /// AVPlayer は共有の置き場に Cookie を保存し、止める設定がないので、掲示板のもの以外を消す
    static func dropVideoCookies() {
        for cookie in cookies?.cookies ?? [] where !isAllowedHost("x" + cookie.domain) {
            cookies?.deleteCookie(cookie)
        }
    }

    var display = Preferences.MediaDisplay.known
    lazy var loader = MediaLoader()
    /// `押して表示` を押したアドレス。組み直しても出したままにする
    var revealed: Set<URL> = []
    /// 今の本文に枠を置いたか。View は配置するまでできないので、数では分からない
    var hasAttachments = false
    /// 再生中の枠。同時に1つだけで、組み直しても同じ枠を使い続ける
    private(set) var playing: MediaView?
    /// TextKit は枠を作り直すので、開いているスレの分は持ち続ける
    private var views: [MediaView.Key: MediaView] = [:]
    var viewsChanged: () -> Void = {}
    var openImage: (URL) -> Void = { _ in }
    var openURL: (URL) -> Void = { _ in }
    var makePlayer: (URL) -> AVPlayer = { AVPlayer(url: $0) }
    var loadWeb: (WKWebView, URLRequest) -> Void = { _ = $0.load($1) }

    var allViews: [MediaView] { Array(views.values) }

    func view(for key: MediaView.Key) -> MediaView {
        // 組み直しても同じ枠を使い、画像の読み直しと再生の中断を避ける
        if let view = views[key] {
            view.describe()
            return view
        }
        let view = MediaView(key: key, context: self)
        views[key] = view
        return view
    }

    /// スレを切り替えるときに、全部捨てる
    func reset() {
        stop()
        views.values.forEach { $0.unload() }
        views = [:]
        revealed = []
        hasAttachments = false
    }

    /// NG で隠すレスの枠は、通信も再生も残さない
    func drop(posts: Set<Int>) {
        for (key, view) in views where posts.contains(key.post) {
            if playing === view { stop() }
            view.unload()
            views[key] = nil
        }
    }

    func play(_ view: MediaView) {
        stop()
        playing = view
        view.start()
    }

    func stop() {
        playing?.halt()
        playing = nil
    }
}

/// 本文に置く枠。大きさは読み込みの前後で変えない
final class MediaAttachment: NSTextAttachment {
    /// 幅 640 の本文に、間をあけて2枚並ぶ大きさ
    static let size = CGSize(width: 316, height: 180)

    private let key: MediaView.Key
    private let context: MediaContext

    @MainActor init(post: Int, link: MediaLink, context: MediaContext) {
        key = MediaView.Key(post: post, link: link)
        self.context = context
        context.hasAttachments = true
        super.init(data: nil, ofType: nil)
        // 空の画像を持たせないと、枠の下に書類のアイコンが描かれる
        image = NSImage(size: Self.size)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: any NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect,
                                   position: CGPoint) -> CGRect {
        // 親を呼ぶと、配置のときに View の係ができる。呼ばないと描くときまでできず、View が本文に置かれない
        _ = super.attachmentBounds(for: attributes, location: location, textContainer: textContainer,
                                   proposedLineFragment: proposedLineFragment, position: position)
        let indent = (attributes[.paragraphStyle] as? NSParagraphStyle)?.headIndent ?? 0
        let width = (textContainer?.size.width ?? proposedLineFragment.width) - indent
        return CGRect(x: 0, y: 0, width: max(1, min(Self.size.width, width)), height: Self.size.height)
    }

    override func viewProvider(for parentView: NSView?, location: any NSTextLocation,
                               textContainer: NSTextContainer?) -> NSTextAttachmentViewProvider? {
        let provider = Provider(textAttachment: self, parentView: parentView,
                                textLayoutManager: textContainer?.textLayoutManager, location: location)
        provider.tracksTextAttachmentViewBounds = false
        return provider
    }

    private final class Provider: NSTextAttachmentViewProvider {
        override func loadView() {
            guard let attachment = textAttachment as? MediaAttachment else { return }
            let key = attachment.key, context = attachment.context
            view = MainActor.assumeIsolated { context.view(for: key) }
        }
    }
}

/// 画像か動画の枠。押すと、出す、大きく見る、再生するのどれかをする
final class MediaView: NSButton, WKNavigationDelegate, WKUIDelegate {
    struct Key: Hashable, Sendable {
        let post: Int
        let link: MediaLink
    }

    let key: Key
    private unowned let context: MediaContext
    private(set) var picture: CGImage?
    private(set) var isFailed = false
    private(set) var loading: Task<Void, Never>?
    private var starting: Task<Void, Never>?
    private(set) var player: AVPlayerView?
    private(set) var web: WKWebView?
    private var status: NSKeyValueObservation?

    init(key: Key, context: MediaContext) {
        self.key = key
        self.context = context
        super.init(frame: NSRect(origin: .zero, size: MediaAttachment.size))
        title = ""
        isBordered = false
        target = self
        action = #selector(pressed)
        setAccessibilityRole(.button)
        describe()
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    private var link: MediaLink { key.link }

    private var isImage: Bool {
        if case .image = link { true } else { false }
    }

    private var isVideo: Bool {
        if case .video = link { true } else { false }
    }

    /// 押すまで通信しない
    private var needsReveal: Bool {
        guard !isVideo, !context.revealed.contains(link.url) else { return false }
        return context.display == .none || context.display == .known && !MediaLink.isKnown(link.url)
    }

    var caption: String? {
        if isFailed { return "表示できません" }
        if needsReveal { return "押して表示" }
        return nil
    }

    fileprivate func describe() {
        let name = switch link {
        case .image: "画像"
        case .video: "動画"
        case .youtube: "YouTube の動画"
        }
        let state = caption ?? (isImage ? (picture == nil ? "読み込み中" : nil) : "再生")
        setAccessibilityLabel(([name] + (state.map { [$0] } ?? [])).joined(separator: "、"))
        needsDisplay = true
    }

    /// 画面の近くにある間、画像を持つ
    func load() {
        guard !isVideo, !isFailed, !needsReveal, picture == nil, loading == nil else { return }
        let url = link.url
        let scale = window?.backingScaleFactor ?? 2
        let box = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        loading = Task { [weak self, loader = context.loader] in
            let data = await loader.data(url)
            var image: CGImage?
            if let data, !Task.isCancelled { image = await MediaLoader.decode(data, fitting: box) }
            guard !Task.isCancelled, let self else { return }
            picture = image
            isFailed = image == nil
            loading = nil
            describe()
        }
        describe()
    }

    func unload() {
        // TextKit は一度作った枠を持ち続けるので、描いた面も捨てる（1枚 0.9 MB）
        layer?.contents = nil
        needsDisplay = true
        guard picture != nil || loading != nil else { return }
        loading?.cancel()
        loading = nil
        picture = nil
        describe()
    }

    @objc private func pressed() {
        if isFailed { return }
        if needsReveal {
            context.revealed.insert(link.url)
            describe()
            load()
        } else if isImage {
            if picture != nil { context.openImage(link.url) }
        } else if context.playing !== self {
            context.play(self)
        }
    }

    // MARK: - 再生

    /// `MediaContext.play` だけが呼ぶ
    func start() {
        switch link {
        case .image:
            break
        case .video(let url):
            // AVPlayer の中の転送は見られないので、先にたどって宛先を確かめる
            starting = Task { [weak self, loader = context.loader] in
                let final = await loader.resolve(url)
                guard !Task.isCancelled, let self else { return }
                // AVPlayer は投稿用の Cookie も送るので、掲示板の上の動画は再生しない
                if let final, !isAllowedHost(final.host() ?? "") { show(context.makePlayer(final)) } else { fail() }
            }
        case .youtube(let id):
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.mediaTypesRequiringUserActionForPlayback = []
            configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
            let web = WKWebView(frame: bounds, configuration: configuration)
            web.navigationDelegate = self
            web.uiDelegate = self
            web.autoresizingMask = [.width, .height]
            addSubview(web)
            self.web = web
            var request = URLRequest(url: Self.embed(id))
            // YouTube は埋め込み元のアプリを名乗らないと再生しない。スレのアドレスは送らない
            request.setValue("https://" + (Bundle.main.bundleIdentifier ?? "itamae").lowercased(),
                             forHTTPHeaderField: "Referer")
            context.loadWeb(web, request)
        }
    }

    private func show(_ avPlayer: AVPlayer) {
        let player = AVPlayerView(frame: bounds)
        player.autoresizingMask = [.width, .height]
        player.player = avPlayer
        status = avPlayer.currentItem?.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in
                guard let self, self.context.playing === self else { return }
                self.fail()
            }
        }
        addSubview(player)
        self.player = player
        avPlayer.play()
    }

    private func fail() {
        context.stop()
        isFailed = true
        describe()
    }

    /// `MediaContext.stop` だけが呼ぶ。プレーヤーは必ず捨てる
    func halt() {
        starting?.cancel()
        starting = nil
        status = nil
        let hadPlayer = player != nil
        player?.player?.pause()
        player?.player?.replaceCurrentItem(with: nil)
        player?.player = nil
        player?.removeFromSuperview()
        player = nil
        if hadPlayer { MediaContext.dropVideoCookies() }
        web?.pauseAllMediaPlayback()
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
    }

    // MARK: - YouTube の中の移動

    static func embed(_ id: String) -> URL {
        URL(string: "https://www.youtube-nocookie.com/embed/\(id)?autoplay=1")!
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard case .youtube(let id) = link, let url = action.request.url else { return .cancel }
        // 埋め込みの中の枠は、プレーヤーが使う
        if action.targetFrame?.isMainFrame == false || action.targetFrame != nil && url == Self.embed(id) { return .allow }
        if action.navigationType == .linkActivated { openOutside(url) }
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { openOutside(url) }
        return nil
    }

    private func openOutside(_ url: URL) {
        if ["http", "https"].contains(url.scheme?.lowercased()) { context.openURL(url) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        // 自分で止めた移動も、ここに来る
        if webView === web, (error as NSError).code != NSURLErrorCancelled, (error as NSError).code != 102 { fail() }
    }

    // MARK: - 表示

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        context.viewsChanged()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternarySystemFill.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        if let picture, bounds.width > 0 {
            let scale = window?.backingScaleFactor ?? 2
            var size = CGSize(width: CGFloat(picture.width) / scale, height: CGFloat(picture.height) / scale)
            let fit = min(1, bounds.width / size.width, bounds.height / size.height)
            size = CGSize(width: size.width * fit, height: size.height * fit)
            let rect = NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                              width: size.width, height: size.height)
            NSImage(cgImage: picture, size: size).draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1,
                                                       respectFlipped: true, hints: nil)
        }
        if let caption {
            let text = NSAttributedString(string: caption, attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor,
            ])
            let size = text.size()
            text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
        } else if !isImage, player == nil, web == nil {
            let configuration = NSImage.SymbolConfiguration(pointSize: 40, weight: .regular)
                .applying(.init(paletteColors: [.white, NSColor(white: 0, alpha: 0.6)]))
            guard let symbol = NSImage(systemSymbolName: "play.circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(configuration) else { return }
            symbol.draw(in: NSRect(x: bounds.midX - symbol.size.width / 2, y: bounds.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height))
        }
    }
}
