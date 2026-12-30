import AppKit
import ItamaeCore
import Observation

/// レスの列
final class PostsViewController: NSViewController, NSTextViewDelegate, NSMenuItemValidation,
    @preconcurrency NSTextLayoutManagerDelegate,
    @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    struct State: Sendable {
        let notice: String?
        let canRetry, isLoading: Bool
        let id: ThreadID?
        let tab: UUID?
        let title: String
        let mark: String?
        let posts: [Post]
        let firstUnread: Int?
        let style: PostStyle
        let showsTree: Bool
        let isAutoUpdate: Bool
        let mine: Set<Int>
        let mediaDisplay: Preferences.MediaDisplay
        let ngEntries: [NGEntry]
        let hidesNG: Bool
    }

    /// 画面の先頭にあるレスと、画面の上端からのずれ
    typealias Anchor = (number: Int, gap: CGFloat)
    /// 画面に最後に置いた段落の、本文での位置と、上端、下端、1行目の上端
    var placed: [(at: Int, top: CGFloat, bottom: CGFloat, line: CGFloat)] = []

    private static let maxTextWidth: CGFloat = 640
    static let inset = NSSize(width: 28, height: 22)
    /// レスへ移るときに、見出しの上に残す高さ。カードの上端が少し下に見える
    static let margin: CGFloat = 18
    /// 浮かぶ書き込み欄の、左右と下の余白
    static let composerMargin: CGFloat = 12

    let model: AppModel
    private let preferences: Preferences
    let noticeBar = NSStackView()
    let notice = NSTextField(labelWithString: "")
    let retryButton = NSButton()
    private let separator = NSBox()
    private(set) lazy var tabBar = TabBar(model: model)
    let titleLine = NSBox()
    let threadTitle = NSTextField(wrappingLabelWithString: "")
    let placeholder = NSTextField(labelWithString: "スレを選んでください")
    let text = PostTextView(usingTextLayoutManager: true)
    let scroll: NSScrollView = PostScrollView()
    let composer: ComposeViewController
    let find = FindBar()
    /// 列の下端のうち、書き込み欄に隠れる高さ
    var covered: CGFloat = 0
    var popover: PostPopover?
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    var confirm: (NSAlert) async -> Bool = { _ in false }
    var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    var animate: (NSScrollView, CGFloat, @escaping @MainActor () -> Void) -> Void = { scroll, y, done in
        NSAnimationContext.runAnimationGroup { _ in
            scroll.contentView.animator().setBoundsOrigin(NSPoint(x: 0, y: y))
        } completionHandler: {
            MainActor.assumeIsolated {
                scroll.reflectScrolledClipView(scroll.contentView)
                done()
            }
        }
    }
    var isAnimating = false
    /// live scroll の間の、いちばん下まで行った位置
    var liveBaseline: CGFloat?
    var stopAnimation: (NSScrollView) -> Void = { scroll in
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            scroll.contentView.animator().setBoundsOrigin(scroll.contentView.bounds.origin)
        }
    }
    /// 自動スクロールで追いかけているか。保存しない
    var isFollowing = false { didSet { onFollowChange() } }
    var canFollow: Bool { !posts.isEmpty }
    var onFollowChange: () -> Void = {}
    /// ツリーで文字を選んでいる間に届き、組み直しを待っている内容
    var held: State?
    /// ツリーで追いかけ始めた後の番号。ここから後のレスは、ツリーの下に番号順で並べる
    var tailFrom: Int?
    var hasTailLine = false
    let media = MediaContext()
    var viewer: MediaViewer?
    var mediaUpdate: Task<Void, Never>?

    var shownID: ThreadID?
    var shownTab: UUID?
    /// タブへ戻ったとき、レスが出たら移る位置
    var resume: ReadingPosition?
    var posts: [Post] = []
    var mine: Set<Int> = []
    var ngEntries: [NGEntry] = []
    var hidesNG = false
    /// NG に当てはまるレス。`表示` を押した分も含む
    var ngMatched: [Int: NGEntry.Kind] = [:]
    /// `表示` を押したレス。スレを開き直すと忘れる
    var revealed: Set<Int> = []
    var style: PostStyle?
    var ranges: [Int: NSRange] = [:]
    /// 表示する順の番号。`ranges` の位置はこの順に並ぶ
    var order: [Int] = []
    /// ツリーで字下げしたレスの幅
    var indents: [Int: CGFloat] = [:]
    var isTree = false
    /// 今の字下げを組んだときの上限
    var builtLimit: CGFloat = 0
    /// 右クリックで切り替えたアスキーアートの表示。開いている間だけ覚える
    var art: [Int: Bool] = [:]
    var hasArt = false
    var builtWidth: CGFloat = 0
    /// 新着の最初の番号
    var firstNew: Int?
    /// ツリーで画面に見えた番号。開いている間だけ覚える
    var seen: Set<Int> = []
    /// 境目の線を前に出しているレス
    var divider: Int?
    /// 開いてから利用者がまだ動かしていなければ、その位置
    var openedAt: CGFloat?
    var selectedPost: Int? { didSet { placeReplyButton() } }
    /// カードごとには作らず、1つを動かす
    let replyButton: NSButton = ReplyButton()
    /// マウスを重ねているレス
    var pointedPost: Int? { didSet { placeReplyButton() } }
    /// マウスで出したポップアップのアンカー。キーで出したものは nil
    var hovered: NSRange?
    var escMonitor: Any?
    var readTask: Task<Void, Never>?
    var isWindowVisible: () -> Bool = { true }
    var readWait: () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) }
    private var resizeTask: Task<Void, Never>?
    var resizeAnchor: Anchor?
    /// 最後に戻した基準と、戻した先の位置
    var restored: (anchor: Anchor, y: CGFloat)?
    /// 画面に出ている文字の配置から取ったカード。表示の順に並ぶ
    var cards: [Card] = []

    /// 通知から移るレス。そのスレの本文が組めたら移る
    var pendingJump: (id: ThreadID, number: Int)?

    init(model: AppModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
        composer = ComposeViewController(model: model)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    var clip: NSClipView { scroll.contentView }
    var layout: NSTextLayoutManager { text.textLayoutManager! }

    override func loadView() {
        notice.font = .systemFont(ofSize: 12)
        notice.lineBreakMode = .byTruncatingTail
        notice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        notice.setContentHuggingPriority(.defaultLow, for: .horizontal)
        retryButton.title = "再読み込み"
        retryButton.bezelStyle = .push
        retryButton.controlSize = .small
        retryButton.target = self
        retryButton.action = #selector(retry)
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "閉じる")!,
                             target: self, action: #selector(closeNotice))
        close.isBordered = false
        noticeBar.setViews([notice, retryButton, close], in: .leading)
        noticeBar.edgeInsets = NSEdgeInsets(top: 4, left: 28, bottom: 4, right: 12)
        separator.boxType = .separator
        titleLine.boxType = .separator
        threadTitle.font = .systemFont(ofSize: 14, weight: .semibold)

        makeTextView()
        connectMedia()
        confirm = { [weak self] alert in
            guard let window = self?.view.window else { return false }
            return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
        }
        find.posts = self
        text.escape = { [weak self] in
            guard let find = self?.find, !find.isHidden else { return false }
            find.close()
            return true
        }

        let background = NSBox()
        background.boxType = .custom
        background.borderWidth = 0
        background.fillColor = .textBackgroundColor
        scroll.backgroundColor = .postPage
        placeholder.textColor = .secondaryLabelColor

        let header = NSStackView(views: [tabBar, noticeBar, separator, find])
        header.orientation = .vertical
        header.spacing = 0
        view = NSView()
        for child in [background, header, threadTitle, titleLine, scroll, placeholder] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        addChild(composer)
        composer.view.translatesAutoresizingMaskIntoConstraints = false
        composer.view.isHidden = true
        composer.onClose = { [weak self] in self?.closeCompose() }
        composer.onResize = { [weak self] in self?.coverChanged() }
        composer.onReplyabilityChange = { [weak self] in self?.placeReplyButton() }
        view.addSubview(composer.view)
        NSLayoutConstraint.activate([
            composer.view.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.composerMargin),
            composer.view.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.composerMargin),
            composer.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.composerMargin),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.topAnchor.constraint(equalTo: view.topAnchor),
            background.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBar.widthAnchor.constraint(equalTo: header.widthAnchor),
            noticeBar.widthAnchor.constraint(equalTo: header.widthAnchor),
            find.widthAnchor.constraint(equalTo: header.widthAnchor),
            threadTitle.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 13),
            threadTitle.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.inset.width),
            threadTitle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.inset.width),
            titleLine.topAnchor.constraint(equalTo: threadTitle.bottomAnchor, constant: 10),
            titleLine.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            titleLine.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: titleLine.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            placeholder.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    private func makeTextView() {
        text.isEditable = false
        // 貼り付け先でも見たままの文字になるように、文字だけをコピーする
        text.isRichText = false
        text.backgroundColor = .postPage
        text.userScrolledUp = { [weak self] in self?.stopFollowing() }
        text.column = { [weak self] in self?.view }
        (scroll as? PostScrollView)?.wheeledUp = { [weak self] in self?.stopFollowing() }
        for (name, action) in [(NSScrollView.willStartLiveScrollNotification, #selector(liveScrollStarted)),
                               (NSScrollView.didLiveScrollNotification, #selector(liveScrolled))] {
            NotificationCenter.default.addObserver(self, selector: action, name: name, object: scroll)
        }
        text.commandClick = { [weak self] in
            guard let self, let link = threadLink(at: $0) else { return false }
            openInNewTab(link)
            return true
        }
        text.extendMenu = { [weak self] menu, point in
            guard let self else { return }
            // 返信、NG、アスキーアートの順に並べる
            let art = artMenu(at: text.characterIndexForInsertion(at: point))
            for item in art.isEmpty ? [] : [.separator()] + art { menu.insertItem(item, at: afterReply(menu)) }
            addNGItems(to: menu, at: point, selected: text.selectionBeforeMenu.first ?? NSRange())
            guard let link = threadLink(at: point) else { return }
            let item = NSMenuItem(title: "新しいタブで開く", action: #selector(openLinkInNewTab(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = link
            menu.insertItem(item, at: 0)
        }
        text.drawCards = { [weak self] in
            self?.drawCards(in: $0)
            self?.find.drawHighlights(in: $0)
        }
        // 組み直しを待っている間は、待っている基準が読んでいた所
        text.holdPosition = { [weak self] in
            guard let self, !isFollowing else { return {} }
            let anchor = resizeAnchor ?? topPost()
                ?? order.first.flatMap { number in headTop(number).map { (number, $0 - clip.bounds.minY) } }
            return { self.restore(anchor) }
        }
        // 利用者が動かしたら、待っている基準は古い
        text.userMoved = { [weak self] in self?.resizeAnchor = nil }
        (scroll as? PostScrollView)?.wheeled = text.userMoved
        text.moveToEnd = { [weak self] in self?.move { self?.endTop() } }
        text.moveToStart = { [weak self] in self?.jumpToStart() }
        text.didLayoutViewport = { [weak self] in
            self?.placeCards()
            // 配置の途中で高さを変えると配置し直しが重なるので、後で合わせる
            Task { self?.fitViewport() }
        }
        text.textContainerInset = Self.inset
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = false
        // 自分で高さを変えると、末尾へ移った後で位置がずれる。高さは fitHeight だけで決める
        text.isVerticallyResizable = false
        text.autoresizingMask = .width
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.linkTextAttributes = [.foregroundColor: NSColor.controlAccentColor, .cursor: NSCursor.pointingHand]
        text.delegate = self
        layout.delegate = self
        text.setAccessibilityLabel("レス")
        text.setAccessibilityCustomRotors([NSAccessibilityCustomRotor(label: "レス", itemSearchDelegate: self)])
        text.addTrackingArea(NSTrackingArea(rect: .zero,
                                            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                            owner: self))
        replyButton.title = "返信"
        replyButton.bezelStyle = .push
        replyButton.controlSize = .small
        replyButton.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        replyButton.target = self
        replyButton.action = #selector(replyClicked)
        replyButton.isHidden = true
        text.addSubview(replyButton)
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        clip.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification,
                                               object: clip)
        clip.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(fitHeight), name: NSView.frameDidChangeNotification,
                                               object: clip)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, model, preferences] in
            for await state in Observations({
                State(notice: model.notice, canRetry: model.canRetry, isLoading: model.isLoadingThread,
                      id: model.thread?.id, tab: model.tab?.key, title: model.thread?.title ?? "",
                      mark: model.thread.flatMap { model.mark($0.id) }, posts: model.thread?.posts ?? [],
                      firstUnread: model.thread?.firstUnread,
                      style: PostStyle(fontName: preferences.fontName, fontSize: preferences.fontSize,
                                       lineSpacing: preferences.lineSpacing, accent: preferences.accent),
                      showsTree: preferences.showsTree,
                      isAutoUpdate: model.thread?.isAutoUpdate ?? false, mine: model.ownPosts,
                      mediaDisplay: preferences.mediaDisplay, ngEntries: model.ngEntries,
                      hidesNG: preferences.hidesNG)
            }) {
                guard let self else { return }
                notice.stringValue = state.notice ?? ""
                notice.toolTip = state.notice
                noticeBar.isHidden = state.notice == nil
                separator.isHidden = state.notice == nil
                retryButton.isHidden = !state.canRetry
                threadTitle.stringValue = [state.title, state.mark.map { "［\($0)］" }].compactMap(\.self).joined(separator: " ")
                placeholder.isHidden = state.id != nil
                titleLine.isHidden = state.id == nil
                scroll.isHidden = state.id == nil
                view.layoutSubtreeIfNeeded()
                show(state)
            }
        }
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        let width = min(Self.maxTextWidth, max(0, scroll.contentSize.width - Self.inset.width * 2))
        guard let container = text.textContainer, container.size.width != width else { return }
        let anchor = resizeAnchor ?? topPost()
        resizeAnchor = anchor
        closePopover()
        container.size = NSSize(width: width, height: 0)
        resizeTask?.cancel()
        let finish = { [weak self] in
            guard let self else { return }
            // 待つ間に動いていれば基準は捨てられているので、組み直す前の今の位置を使う
            let anchor = resizeAnchor ?? topPost()
            // 字下げの上限と、アスキーアートの縮め方は幅で変わる
            if !posts.isEmpty, isTree && builtLimit != indentLimit || hasArt && builtWidth != textWidth { rebuild() }
            finishLayout()
            restore(anchor)
            resizeAnchor = nil
        }
        // 1000 レスの配置し直しは 0.2 秒ほどかかるので、ドラッグ中は止まるまで待つ
        guard view.inLiveResize else { return finish() }
        resizeTask = Task {
            try? await Task.sleep(for: .milliseconds(200))
            if !Task.isCancelled { finish() }
        }
    }
}
