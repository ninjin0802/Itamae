import AppKit
import AVKit
import ItamaeCore
import Observation
import WebKit

private let cardPadding = NSSize(width: 16, height: 12)

/// カードを文字の後ろに描くため、背景の描画に足す
final class PostTextView: NSTextView {
    var drawCards: (NSRect) -> Void = { _ in }
    var didLayoutViewport: () -> Void = {}
    /// 今の位置を覚え、戻す処理を返す
    var holdPosition: () -> () -> Void = { {} }
    /// 利用者がキーかホイールを使った
    var userMoved: () -> Void = {}
    /// `⌘` を押しながらのクリックを処理したら true
    var commandClick: (NSPoint) -> Bool = { _ in false }
    /// 右クリックのメニューに項目を足す入口
    var extendMenu: (NSMenu, NSPoint) -> Void = { _, _ in }
    var moveToEnd: () -> Void = {}
    var moveToStart: () -> Void = {}
    /// 利用者がキーかドラッグで上へ動かした
    var userScrolledUp: () -> Void = {}
    /// Esc を使ったら true
    var escape: () -> Bool = { false }
    /// この列の view
    var column: () -> NSView? = { nil }

    // ページ送りは後から動くことがあるので、キーの意味と実際の位置の両方を見る
    override func keyDown(with event: NSEvent) {
        userMoved()
        if event.keyCode == 53, escape() { return }
        let before = visibleRect.minY
        // ↑、Page Up、Home、⇧Space
        if before > 0, [126, 116, 115].contains(event.keyCode)
            || (event.keyCode == 49 && event.modifierFlags.contains(.shift)) { userScrolledUp() }
        super.keyDown(with: event)
        if visibleRect.minY < before - 1 { userScrolledUp() }
    }

    // NSTextView は上に重なる物（子のボタン、書き込み欄、ポップアップ）の上でも縦棒にする
    override func mouseMoved(with event: NSEvent) {
        let hit = hit(event)
        if setOverlayCursor(event, hit) { return }
        super.mouseMoved(with: event)
        // 上の物から本文へ戻ったときに、矢印が残らないようにする。境目や列の外では足さない
        if hit === self, let update = NSEvent.enterExitEvent(
            with: .cursorUpdate, location: event.locationInWindow, modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, eventNumber: 0,
            trackingNumber: 0, userData: nil) { super.cursorUpdate(with: update) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if !setOverlayCursor(event, hit(event)) { super.cursorUpdate(with: event) }
    }

    private func hit(_ event: NSEvent) -> NSView? {
        window?.contentView?.superview?.hitTest(event.locationInWindow)
    }

    /// ポインタが本文に重なる物の上なら、その物のカーソルにして true
    private func setOverlayCursor(_ event: NSEvent, _ hit: NSView?) -> Bool {
        // 列の境目（祖先に当たる）と列の外は、ほかの物のカーソルなので触らない。拡大表示は列の外に載る
        guard let hit, hit !== self, visibleRect.contains(convert(event.locationInWindow, from: nil)),
              hit is MediaViewer || column().map(hit.isDescendant(of:)) == true
        else { return false }
        let views = sequence(first: hit, next: \.superview)
        // 埋め込みのプレーヤーは、自分でカーソルを変える
        if views.contains(where: { $0 is WKWebView || $0 is AVPlayerView }) { return true }
        if views.contains(where: { $0 is MediaView }) {
            NSCursor.pointingHand.set()
        } else if (hit as? NSText)?.isSelectable == true || (hit as? NSTextField)?.isEditable == true {
            NSCursor.iBeam.set()
        } else {
            NSCursor.arrow.set()
        }
        return true
    }

    // ドラッグでの選択は、離すまでこの中で動く
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), commandClick(convert(event.locationInWindow, from: nil)) { return }
        let before = visibleRect.minY
        super.mouseDown(with: event)
        if visibleRect.minY < before - 1 { userScrolledUp() }
    }

    // 標準の末尾への移動は見積もりの位置へ飛ぶので、実際の位置へ直す
    override func moveToEndOfDocument(_ sender: Any?) {
        super.moveToEndOfDocument(sender)
        moveToEnd()
    }

    override func scrollToEndOfDocument(_ sender: Any?) { moveToEnd() }

    // AppKit はこの中で本文を送る（先頭では1行目が上端へ来る）ので、直前の位置へ戻す
    override func viewDidEndLiveResize() {
        let restore = holdPosition()
        super.viewDidEndLiveResize()
        restore()
    }

    override func moveToBeginningOfDocument(_ sender: Any?) { moveToStart() }

    // 公開されたのは macOS 27 からなので、26 では親にあるときだけ呼ぶ
    // 宣言も 27 の SDK からなので、26 の SDK（CI の Xcode 26）では override を付けない
    #if compiler(>=6.4)
    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) { didLayout(controller) }
    #else
    @objc func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) { didLayout(controller) }
    #endif

    private func didLayout(_ controller: NSTextViewportLayoutController) {
        let selector = #selector(NSTextViewportLayoutControllerDelegate.textViewportLayoutControllerDidLayout(_:))
        if let method = class_getInstanceMethod(NSTextView.self, selector) {
            typealias Function = @convention(c) (AnyObject, Selector, NSTextViewportLayoutController) -> Void
            unsafeBitCast(method_getImplementation(method), to: Function.self)(self, selector, controller)
        }
        didLayoutViewport()
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawCards(rect)
    }

    /// 右クリックで標準の動きが選び直す前の、利用者が選んでいた範囲
    private(set) var selectionBeforeMenu: [NSRange] = []
    private var selectionInMenu: [NSRange] = []

    override func menu(for event: NSEvent) -> NSMenu? {
        selectionBeforeMenu = selectedRanges.map(\.rangeValue)
        // 標準のメニューは使い回されるかもしれないので、写してから足す
        let menu = super.menu(for: event)?.copy() as? NSMenu ?? NSMenu()
        selectionInMenu = selectedRanges.map(\.rangeValue)
        extendMenu(menu, convert(event.locationInWindow, from: nil))
        return menu
    }

    // 標準の動きが選んだ単語が残ると、次の引用がその単語だけになる
    override func didCloseMenu(_ menu: NSMenu, with event: NSEvent?) {
        super.didCloseMenu(menu, with: event)
        let before = selectionBeforeMenu, picked = selectionInMenu
        guard before != picked, let end = before.map({ NSMaxRange($0) }).max() else { return }
        let shown = (string as NSString).substring(to: min(end, (string as NSString).length))
        // 項目の動作はこの通知より後に届くことがあるので、メニューの操作がすべて終わってから戻す
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                // 項目が選択を変えたか、本文が作り直されていれば触らない
                guard let self, self.selectedRanges.map(\.rangeValue) == picked, self.string.hasPrefix(shown),
                      end <= (self.string as NSString).length else { return }
                self.selectedRanges = before.map { NSValue(range: $0) }
            }
        }
    }

    /// `range` の文字。画像と動画の枠と、添えた元のレスの行は除く
    func characters(in range: NSRange) -> String {
        guard let storage = textStorage else { return "" }
        var found = ""
        storage.enumerateAttributes(in: range) { attributes, part, _ in
            if attributes[.postMedia] == nil, attributes[.postSource] == nil {
                found += (storage.string as NSString).substring(with: part)
            }
        }
        return found
    }

    // 画像と動画の枠と、添えた元のレスの行は、コピーした文字に入れない
    override func writeSelection(to pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        // ⌘C は古い名前の型で呼ぶ
        guard type == .string || type.rawValue == "NSStringPboardType"
        else { return super.writeSelection(to: pboard, type: type) }
        let selections = selectedRanges.map { characters(in: $0.rangeValue) }
        return pboard.setString(selections.joined(separator: "\n"), forType: type)
    }
}

/// 見出しに重なっても読めるように、地の色を敷く
private final class ReplyButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.postCard.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        super.draw(dirtyRect)
    }
}

/// 段のあるマウスのホイールは live scroll の通知が来ないことがあるので、ここで受ける
private final class PostScrollView: NSScrollView {
    var wheeledUp: () -> Void = {}
    var wheeled: () -> Void = {}

    // scrollWheel を足しても、滑らかなスクロールを保つ
    override class var isCompatibleWithResponsiveScrolling: Bool { true }

    override func scrollWheel(with event: NSEvent) {
        wheeled()
        // 指の操作は live scroll の通知で見る。動きは後から付くことがあるので、回した向きで決める
        if event.phase.isEmpty, event.momentumPhase.isEmpty, event.scrollingDeltaY > 0, contentView.bounds.minY > 0 {
            wheeledUp()
        }
        super.scrollWheel(with: event)
    }
}

/// 「ここから新着」の左右に線を引く
private final class DividerFragment: NSTextLayoutFragment {
    private var width: CGFloat { textLayoutManager?.textContainer?.size.width ?? 0 }

    override var renderingSurfaceBounds: CGRect {
        super.renderingSurfaceBounds.union(CGRect(x: -layoutFragmentFrame.minX - cardPadding.width, y: 0,
                                                  width: width + cardPadding.width * 2, height: layoutFragmentFrame.height))
    }

    override func draw(at point: CGPoint, in context: CGContext) {
        super.draw(at: point, in: context)
        guard let line = textLineFragments.first else { return }
        let text = line.typographicBounds
        // 線の端はカードの端にそろえる
        let left = point.x - layoutFragmentFrame.minX - cardPadding.width
        let right = left + width + cardPadding.width * 2
        let y = point.y + text.midY
        // 色は境目の文字と同じにする
        let color = line.attributedString.attribute(.foregroundColor, at: line.characterRange.location, effectiveRange: nil)
        context.setFillColor(((color as? NSColor) ?? .controlAccentColor).withAlphaComponent(0.5).cgColor)
        context.fill(CGRect(x: left, y: y, width: point.x + text.minX - 10 - left, height: 1))
        context.fill(CGRect(x: point.x + text.maxX + 10, y: y, width: right - point.x - text.maxX - 10, height: 1))
    }
}

/// レスの列
final class PostsViewController: NSViewController, NSTextViewDelegate, NSMenuItemValidation,
    @preconcurrency NSTextLayoutManagerDelegate,
    @preconcurrency NSAccessibilityCustomRotorItemSearchDelegate {
    private struct State: Sendable {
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
    private typealias Anchor = (number: Int, gap: CGFloat)
    /// 画面に最後に置いた段落の、本文での位置と、上端、下端、1行目の上端
    private var placed: [(at: Int, top: CGFloat, bottom: CGFloat, line: CGFloat)] = []

    private static let maxTextWidth: CGFloat = 640
    private static let inset = NSSize(width: 28, height: 22)
    /// レスへ移るときに、見出しの上に残す高さ。カードの上端が少し下に見える
    private static let margin: CGFloat = 18
    /// 浮かぶ書き込み欄の、左右と下の余白
    private static let composerMargin: CGFloat = 12

    private let model: AppModel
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
    private var covered: CGFloat = 0
    private(set) var popover: PostPopover?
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
    private var isAnimating = false
    /// live scroll の間の、いちばん下まで行った位置
    private var liveBaseline: CGFloat?
    var stopAnimation: (NSScrollView) -> Void = { scroll in
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            scroll.contentView.animator().setBoundsOrigin(scroll.contentView.bounds.origin)
        }
    }
    /// 自動スクロールで追いかけているか。保存しない
    private(set) var isFollowing = false { didSet { onFollowChange() } }
    var canFollow: Bool { !posts.isEmpty }
    var onFollowChange: () -> Void = {}
    /// ツリーで文字を選んでいる間に届き、組み直しを待っている内容
    private var held: State?
    /// ツリーで追いかけ始めた後の番号。ここから後のレスは、ツリーの下に番号順で並べる
    private var tailFrom: Int?
    private var hasTailLine = false
    let media = MediaContext()
    private(set) var viewer: MediaViewer?
    private var mediaUpdate: Task<Void, Never>?

    private var shownID: ThreadID?
    private var shownTab: UUID?
    /// タブへ戻ったとき、レスが出たら移る位置
    private var resume: ReadingPosition?
    private var posts: [Post] = []
    private var mine: Set<Int> = []
    private var ngEntries: [NGEntry] = []
    private var hidesNG = false
    /// NG に当てはまるレス。`表示` を押した分も含む
    private var ngMatched: [Int: NGEntry.Kind] = [:]
    /// `表示` を押したレス。スレを開き直すと忘れる
    private var revealed: Set<Int> = []
    private var style: PostStyle?
    private(set) var ranges: [Int: NSRange] = [:]
    /// 表示する順の番号。`ranges` の位置はこの順に並ぶ
    private(set) var order: [Int] = []
    /// ツリーで字下げしたレスの幅
    private var indents: [Int: CGFloat] = [:]
    private var isTree = false
    /// 今の字下げを組んだときの上限
    private var builtLimit: CGFloat = 0
    /// 右クリックで切り替えたアスキーアートの表示。開いている間だけ覚える
    private var art: [Int: Bool] = [:]
    private var hasArt = false
    private var builtWidth: CGFloat = 0
    /// 新着の最初の番号
    private var firstNew: Int?
    /// ツリーで画面に見えた番号。開いている間だけ覚える
    private var seen: Set<Int> = []
    /// 境目の線を前に出しているレス
    private(set) var divider: Int?
    /// 開いてから利用者がまだ動かしていなければ、その位置
    private var openedAt: CGFloat?
    private(set) var selectedPost: Int? { didSet { placeReplyButton() } }
    /// カードごとには作らず、1つを動かす
    let replyButton: NSButton = ReplyButton()
    /// マウスを重ねているレス
    private var pointedPost: Int? { didSet { placeReplyButton() } }
    /// マウスで出したポップアップのアンカー。キーで出したものは nil
    private var hovered: NSRange?
    private var escMonitor: Any?
    private(set) var readTask: Task<Void, Never>?
    var isWindowVisible: () -> Bool = { true }
    var readWait: () async -> Void = { try? await Task.sleep(for: .milliseconds(300)) }
    private var resizeTask: Task<Void, Never>?
    private var resizeAnchor: Anchor?
    /// 最後に戻した基準と、戻した先の位置
    private var restored: (anchor: Anchor, y: CGFloat)?
    /// 画面に出ている文字の配置から取ったカード。表示の順に並ぶ
    private(set) var cards: [Card] = []

    init(model: AppModel, preferences: Preferences) {
        self.model = model
        self.preferences = preferences
        composer = ComposeViewController(model: model)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    private var clip: NSClipView { scroll.contentView }
    private var layout: NSTextLayoutManager { text.textLayoutManager! }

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

    // MARK: - 書き込み欄

    var isComposeOpen: Bool { !composer.view.isHidden }

    func openCompose() {
        guard model.thread != nil else { return }
        setCompose(open: true)
        composer.focus()
        view.layoutSubtreeIfNeeded()
        coverChanged()
    }

    func closeCompose() {
        setCompose(open: false)
        view.window?.makeFirstResponder(text)
    }

    // MARK: - 返信

    var canReply: Bool { shownID != nil && shownID == model.thread?.id && composer.canReply }

    /// 選んでいて、画面に見えているレス
    var replyTarget: Int? { selectedPost.flatMap { cardRect($0)?.intersects(readable) == true ? $0 : nil } }

    /// ボタン、右クリック、キーの入口
    func reply(to number: Int, quoting quote: String = "") {
        guard canReply, ranges[number] != nil else { return }
        openCompose()
        composer.reply(to: number, quoting: quote)
    }

    /// 引用する文字。`selection` がレスの本文にかかっていればその部分、なければ本文の全部
    private func quotation(of number: Int, selection: [NSRange]) -> String {
        guard let range = ranges[number] else { return "" }
        // 見出しより後が本文
        let start = headLocation(range)
        let head = (text.string as NSString).range(of: "\n", range: NSRange(location: start, length: NSMaxRange(range) - start))
        let body = NSRange(location: NSMaxRange(head), length: NSMaxRange(range) - NSMaxRange(head))
        func characters(_ range: NSRange) -> String {
            text.characters(in: range).replacingOccurrences(of: "\u{FFFC}", with: "")
        }
        let selected = selection.map { NSIntersectionRange($0, body) }.filter { $0.length > 0 }.map(characters)
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return selected.isEmpty ? characters(body) : selected.joined(separator: "\n")
    }

    @objc private func replyClicked() { reply(to: replyButton.tag) }

    @objc private func replyFromMenu(_ sender: NSMenuItem) {
        reply(to: sender.tag, quoting: sender.representedObject as? String ?? "")
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        item.action != #selector(replyFromMenu(_:)) || canReply
    }

    // リンクと画像の上は、標準のメニューのままにする
    func textView(_ view: NSTextView, menu: NSMenu, for event: NSEvent, at charIndex: Int) -> NSMenu? {
        let point = view.convert(event.locationInWindow, from: nil)
        let index = view.characterIndexForInsertion(at: point)
        let isOnItem = [index, index - 1].contains { at in
            guard at >= 0, at < text.textStorage!.length else { return false }
            var range = NSRange()
            let attributes = text.textStorage!.attributes(at: at, effectiveRange: &range)
            guard attributes[.link] != nil || attributes[.attachment] != nil else { return false }
            return rects(range).contains { $0.contains(point) }
        }
        guard !isOnItem, let number = cards.first(where: { $0.rect.contains(point) })?.number else { return menu }
        // メニューを出している間に本文が変わっても、押した時点の内容を引用する
        let quote = quotation(of: number, selection: text.selectionBeforeMenu)
        for (index, (title, quoted)) in [("このレスに返信", ""), ("引用して返信", quote)].enumerated() {
            let item = NSMenuItem(title: title, action: #selector(replyFromMenu(_:)), keyEquivalent: "")
            item.target = self
            item.tag = number
            item.representedObject = quoted
            menu.insertItem(item, at: index)
        }
        menu.insertItem(.separator(), at: 2)
        return menu
    }

    private func placeReplyButton() {
        guard canReply, let number = pointedPost ?? selectedPost, let style,
              let card = cards.first(where: { $0.number == number })?.rect
        else { return replyButton.isHidden = true }
        replyButton.tag = number
        replyButton.setAccessibilityLabel(">>\(number) に返信")
        let size = replyButton.fittingSize
        let line = NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: (style.fontSize * 0.87).rounded()))
        replyButton.frame = NSRect(x: card.maxX - size.width - 8, y: card.minY + cardPadding.height + (line - size.height) / 2,
                                   width: size.width, height: size.height)
        replyButton.isHidden = false
    }

    private func setCompose(open: Bool) {
        closePopover()
        composer.view.isHidden = !open
        if !open { coverChanged() }
    }

    /// 欄の後ろを除いた、読める範囲（本文の座標）
    private var readable: NSRect {
        var rect = clip.bounds
        rect.size.height = max(0, rect.height - covered)
        return rect
    }

    /// 本文の下に欄の分の空きを足す。末尾を見ていれば末尾のまま、途中なら読んでいる位置を動かさない
    private func coverChanged() {
        let height = isComposeOpen ? composer.view.frame.height + Self.composerMargin : 0
        guard height != covered else { return }
        let wasAtEnd = !posts.isEmpty && isAtEnd
        let anchor = topPost()
        let before = clip.bounds.minY
        covered = height
        scroll.scrollerInsets.bottom = height
        fitHeight()
        if wasAtEnd { move { [self] in endTop() } } else { restore(anchor) }
        if let openedAt, abs(openedAt - before) < 1 { self.openedAt = clip.bounds.minY }
        scheduleRead()
    }

    // 本文の下の空きには欄の分も含むので、欄の有無で式は変わらない
    private var isAtEnd: Bool { clip.bounds.maxY >= text.frame.height - Self.inset.height }

    // MARK: - 本文

    /// 通知から移るレス。そのスレの本文が組めたら移る
    private var pendingJump: (id: ThreadID, number: Int)?

    func jump(to number: Int, in id: ThreadID) {
        pendingJump = (id, number)
        applyJump()
    }

    private func applyJump() {
        guard let jump = pendingJump, jump.id == shownID else { return }
        // 選択のせいで反映を待っている分は、選択を外して出してから移る
        if ranges[jump.number] == nil, let held, held.posts.contains(where: { $0.number == jump.number }) {
            text.setSelectedRange(NSRange())
            return show(held)
        }
        guard ranges[jump.number] != nil else { return }
        pendingJump = nil
        show(post: jump.number)
        select(post: jump.number)
    }

    private func show(_ state: State) {
        // ほかの位置合わせが済んだ後で移る
        defer { applyJump() }
        // 読み込みで `canFollow` が変わる
        defer { onFollowChange() }
        if state.id != shownID || state.tab != shownTab {
            rememberPosition()
            stopFollowing()
            shownID = state.id
            shownTab = state.tab
            resume = state.tab.flatMap { model.positions[$0] }
            readTask?.cancel()
            closePopover()
            held = nil
            tailFrom = nil
            closeViewer()
            media.reset()
            find.close()
            posts = []
            mine = []
            ngMatched = [:]
            revealed = []
            ranges = [:]
            order = []
            indents = [:]
            seen = []
            art = [:]
            hasArt = false
            firstNew = nil
            divider = nil
            pointedPost = nil
            selectedPost = nil
            openedAt = nil
            replace(NSRange(location: 0, length: text.textStorage!.length), with: NSAttributedString())
            finishLayout()
            scrollTo(0)
            // 空のタブには書き込み先がない
            if state.id == nil { setCompose(open: false) }
        }
        // 開いた直後の読み込みが終わったら、それより後の更新では位置を動かさない
        defer { if !state.isLoading, !posts.isEmpty { openedAt = nil } }
        // 番号順とツリーを切り替えたら外し、下に並べた分も組み直しで戻す
        if state.showsTree != isTree {
            stopFollowing()
            tailFrom = nil
        }
        guard !state.posts.isEmpty, state.posts != posts || state.style != style || state.showsTree != isTree
                || state.mine != mine || state.mediaDisplay != media.display
                || state.ngEntries != ngEntries || state.hidesNG != hidesNG
        else { return }

        // ツリーは全体を組み直すので、選んでいる間に自動で届いた分は後にする
        if state.isAutoUpdate, isTree, tailFrom == nil, state.showsTree, state.style == style, state.posts.count > posts.count,
           state.ngEntries == ngEntries, state.hidesNG == hidesNG,
           text.selectedRange().length > 0 {
            held = state
            return
        }
        held = nil
        // 範囲を変えたら枠を作り直し、前の失敗や「押して表示」を持ち越さない
        if state.mediaDisplay != media.display { media.reset() }
        let isFirst = posts.isEmpty
        // ツリーは途中に入るので、下に並べているときだけ末尾に足すだけで済む
        let isSameOrder = state.showsTree == isTree && (!isTree || tailFrom != nil)
        let isAppend = !isFirst && isSameOrder && state.style == style && state.mediaDisplay == media.display
            && state.posts.starts(with: posts)
            && state.mine.symmetricDifference(mine).allSatisfy { $0 > posts.count }
            && state.ngEntries == ngEntries && state.hidesNG == hidesNG
        // 末尾では高さの端数で位置がわずかにずれる
        let isUnmoved = openedAt.map { abs($0 - clip.bounds.minY) < 1 } ?? false
        var anchor = isFirst ? nil : topPost()
        let added = state.posts.count != posts.count
        // ポップアップは下で閉じるので、その前に調べる
        let follows = isFollowing && !isFirst && isSameOrder
            && state.posts.count > posts.count && !isBusy
        closePopover()
        style = state.style
        text.linkTextAttributes = [.foregroundColor: state.style.accentColor, .cursor: NSCursor.pointingHand]
        isTree = state.showsTree
        mine = state.mine
        media.display = state.mediaDisplay
        // 追加だけなら届いた分を調べる
        if isAppend {
            ngMatched.merge(NG.matches(Array(state.posts[posts.count...]), state.ngEntries, mine: mine)) { $1 }
        } else {
            // 登録し直したら、前に `表示` を押したレスも畳む
            if state.ngEntries != ngEntries { revealed = [] }
            ngEntries = state.ngEntries
            hidesNG = state.hidesNG
            ngMatched = NG.matches(state.posts, ngEntries, mine: mine)
            media.drop(posts: Set(folded.keys))
            anchor = anchor.map(kept)
        }
        // 線は、開いた時点か増えた時点の位置から動かさない
        if added { firstNew = state.firstUnread.flatMap { $0 > 1 ? $0 : nil } ?? firstNew }

        if isAppend {
            removeDivider()
            let start = text.textStorage!.length
            let added = Array(state.posts[posts.count...])
            let rendered = PostRenderer.render(added, style: state.style, newFrom: isTree ? firstNew : nil, mine: mine,
                                               media: media, ng: folded, hidesNG: hidesNG, width: textWidth, art: art,
                                               sources: isTree ? sources(of: added, in: state.posts) : [:])
            hasArt = hasArt || rendered.hasArt
            replace(NSRange(location: start, length: 0), with: rendered.text)
            ranges.merge(rendered.ranges.mapValues { NSRange(location: $0.location + start, length: $0.length) }) { $1 }
            order += state.posts[posts.count...].map(\.number).filter { ranges[$0] != nil }
            posts = state.posts
            if isTree { insertTailLine() } else { insertDivider(before: firstNew) }
        } else {
            posts = state.posts
            rebuild()
        }
        finishLayout()

        if isFirst, let resume = resume.flatMap(resumed) {
            // タブへ戻ったら、新着の境目ではなく読んでいた所を出す
            restore(resume)
            openedAt = nil
        } else if isFirst {
            // 新着がないのは全部読んだスレだけなので、末尾から見せる
            // 新着が全部隠れているときも、末尾から見せる
            let hasUnread = state.firstUnread.map { first in order.contains { $0 >= first } } ?? false
            move { [self] in newTop() ?? (hasUnread ? 0 : endTop()) }
            openedAt = clip.bounds.minY
        } else if isUnmoved, added, newTop() != nil {
            move { [self] in newTop() }
            openedAt = nil
        } else {
            restore(anchor)
            if follows { scrollToEnd() }
        }
        resume = nil
        find.refresh()
        scheduleRead()
    }

    private func rememberPosition() {
        guard let shownTab, let shownID, !posts.isEmpty else { return }
        // 先頭にいるときは `topPost` が nil なので、最初のレスからのずれで覚える
        let position = clip.bounds.minY > 0 ? topPost()
            : order.first.flatMap { number in top(of: number).map { (number: number, gap: $0) } }
        if let position { model.remember(position, tab: shownTab, thread: shownID) }
    }

    /// 選択とポップアップの間は、追いかける動きを待つ
    private var isBusy: Bool {
        text.selectedRange().length > 0 || popover != nil
    }

    func follow() {
        guard canFollow else { return }
        isFollowing = true
        // 開いた直後の読み込みで、新着の境目へ戻さない
        openedAt = nil
        if isTree, tailFrom == nil { tailFrom = posts.last.map { $0.number + 1 } }
        jumpToEnd()
    }

    /// 下に並べたレスを、ツリーの中の位置へ戻す
    func untail() {
        guard tailFrom != nil else { return }
        tailFrom = nil
        redraw()
    }

    /// 画面の先頭のレスを動かさずに組み直す
    private func redraw() {
        closePopover()
        let anchor = topPost()
        rebuild()
        finishLayout()
        restore(anchor)
        find.refresh()
    }

    func stopFollowing() {
        guard isFollowing else { return }
        if isAnimating {
            isAnimating = false
            stopAnimation(scroll)
        }
        isFollowing = false
    }

    @objc private func liveScrollStarted() {
        resizeAnchor = nil
        if isAnimating {
            isAnimating = false
            stopAnimation(scroll)
        }
        liveBaseline = clamped(clip.bounds.minY)
    }

    // 跳ね返りと、見積もり直しで下端が縮むのは、上への操作にしない
    @objc private func liveScrolled() {
        guard let baseline = liveBaseline else { return }
        let y = clamped(clip.bounds.minY)
        if y < clamped(baseline) - 1 { stopFollowing() }
        liveBaseline = max(baseline, y)
    }

    func jumpToEnd() {
        move { [self] in endTop() }
    }

    func jumpToStart() {
        stopFollowing()
        move { 0 }
    }

    /// 1画面分進む（1）か戻る（-1）
    func page(_ step: CGFloat) {
        guard canFollow else { return }
        if step < 0, clip.bounds.minY > 0 { stopFollowing() }
        let y = clip.bounds.minY + step * (readable.height - scroll.verticalPageScroll)
        move { y }
    }

    private func scrollToEnd() {
        guard !reducesMotion(), let end = endTop() else { return move { [self] in endTop() } }
        isAnimating = true
        animate(scroll, clamped(end)) { [weak self] in
            // 利用者が動かすか止めるかしていれば引き戻さない。見積もりが変わって目標からずれただけなら直す
            guard let self, isAnimating else { return }
            isAnimating = false
            move { [self] in endTop() }
        }
    }

    /// 最後のカードが画面の下端（欄を開いていればその上）に来る位置
    private func endTop() -> CGFloat? {
        order.last.flatMap(cardRect).map { ($0.maxY + Self.inset.height + covered).rounded(.up) - clip.bounds.height }
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        guard held != nil, text.selectedRange().length == 0 else { return }
        // 選択の通知の中では本文を入れ替えない
        Task {
            guard let held, text.selectedRange().length == 0 else { return }
            show(held)
        }
    }

    private var textWidth: CGFloat { text.textContainer?.size.width ?? 0 }

    private var indentLimit: CGFloat { PostRenderer.indent(depth: .max, width: textWidth) }

    /// 本文の全体を今の順で組み直す
    private func rebuild() {
        guard let style else { return }
        let rendered: RenderedThread
        indents = [:]
        builtLimit = indentLimit
        builtWidth = textWidth
        if isTree {
            // 返信先を調べる解析と本文の組み立てで、同じ結果を使う
            let bodies = Dictionary(uniqueKeysWithValues: posts.map { ($0.number, PostBody.parse($0.rawBody)) })
            let end = tailFrom ?? .max
            let rows = ReplyTree.arrange(posts.filter { $0.number < end }) { bodies[$0.number]! }
            let tail = posts.filter { $0.number >= end }
            let shown = rows.map(\.post) + tail
            let width = text.textContainer?.size.width ?? 0
            for row in rows where row.depth > 0 {
                indents[row.post.number] = PostRenderer.indent(depth: row.depth, width: width)
            }
            order = shown.map(\.number)
            rendered = PostRenderer.render(shown, style: style, indents: indents, newFrom: firstNew,
                                           mine: mine, media: media, ng: folded, hidesNG: hidesNG,
                                           width: width, art: art, sources: sources(of: tail, in: posts)) {
                bodies[$0.number]!
            }
        } else {
            order = posts.map(\.number)
            rendered = PostRenderer.render(posts, style: style, mine: mine, media: media, ng: folded, hidesNG: hidesNG,
                                           width: textWidth, art: art)
        }
        order.removeAll { rendered.ranges[$0] == nil }
        replace(NSRange(location: 0, length: text.textStorage!.length), with: rendered.text)
        ranges = rendered.ranges
        hasArt = rendered.hasArt
        divider = nil
        hasTailLine = false
        if isTree { insertTailLine() } else { insertDivider(before: firstNew) }
    }

    /// 下に並べた返信に添える、元のレスの1行
    private func sources(of tail: [Post], in all: [Post]) -> [Int: String] {
        let folded = folded
        var found: [Int: String] = [:]
        for post in tail {
            let anchors = PostBody.parse(post.rawBody).lazy.compactMap { segment -> Int? in
                guard case .anchor(let range, _) = segment, range.count == 1 else { return nil }
                return range.lowerBound
            }
            guard let number = anchors.first, number < post.number, folded[number] == nil,
                  let source = all.first(where: { $0.number == number }),
                  let line = PostBody.plainText(source.rawBody).split(whereSeparator: \.isNewline)
                      .lazy.map({ $0.trimmingCharacters(in: .whitespaces) }).first(where: { !$0.isEmpty })
            else { continue }
            found[post.number] = "↳ >>\(number) \(line)"
        }
        return found
    }

    private func replace(_ range: NSRange, with string: NSAttributedString) {
        // 本文での位置がずれるので、次に画面へ置くまで使わない
        placed = []
        text.textContentStorage!.performEditingTransaction {
            text.textStorage!.replaceCharacters(in: range, with: string)
        }
    }

    private func insertDivider(before number: Int?) {
        divider = number.flatMap { insertLine("ここから新着", before: $0) }
    }

    private func insertTailLine() {
        guard !hasTailLine, let tailFrom else { return }
        hasTailLine = insertLine("ここから新着順", before: tailFrom) != nil
    }

    /// 境目のレスが隠れていれば、次に出ているレスの前に引く。引けたら、その番号を返す
    private func insertLine(_ label: String, before first: Int) -> Int? {
        guard let number = order.first(where: { $0 >= first }), let at = ranges[number]?.location, let style
        else { return nil }
        let line = PostRenderer.divider(style: style, label: label)
        replace(NSRange(location: at, length: 0), with: line)
        shift(from: number, by: line.length)
        return number
    }

    private func removeDivider() {
        guard let number = divider, let at = ranges[number]?.location, let style else { return }
        let length = PostRenderer.divider(style: style).length
        replace(NSRange(location: at - length, length: length), with: NSAttributedString())
        shift(from: number, by: -length)
        divider = nil
    }

    private func shift(from number: Int, by length: Int) {
        guard let start = order.firstIndex(of: number) else { return }
        for key in order[start...] { ranges[key]!.location += length }
    }

    /// 表示の順で、`isBefore` が成り立たなくなる最初の位置（二分探索）
    private func firstIndex(after isBefore: (NSRange) -> Bool) -> Int {
        var low = 0, high = order.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(ranges[order[middle]]!) { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // TextKit 2 は画面外の高さが見積もりなので、全体を配置して位置を確かなものにする
    private func finishLayout() {
        layout.ensureLayout(for: layout.documentRange)
        fitHeight()
        text.needsDisplay = true
        media.viewsChanged()
    }

    // sizeToFit は内容が増えても高さが追いつかないことがある
    @objc private func fitHeight() {
        setHeight((order.last.flatMap(cardRect).map { $0.maxY + Self.inset.height }
                   ?? layout.usageBoundsForTextContainer.maxY + Self.inset.height * 2) + covered)
    }

    private func setHeight(_ height: CGFloat) {
        // 半端な高さは後で画素に合わせて直され、そのたびに読んでいた位置がずれる
        let height = max(ceil(height), clip.bounds.height)
        if height != text.frame.height { text.setFrameSize(NSSize(width: text.frame.width, height: height)) }
    }

    // TextKit の見積もりが変わると文字が縮んだり伸びたりするので、画面に置いた実際の下端に高さを合わせる
    private func fitViewport() {
        // 全部隠れていると、下の「まだ続く」が成り立ち続けて高さが増える
        guard !order.isEmpty, let viewport = layout.textViewportLayoutController.viewportRange else { return }
        if let last = cards.last, last.number == order.last, offset(viewport.endLocation) >= text.textStorage!.length {
            setHeight(last.rect.maxY + Self.inset.height + covered)
            if clip.bounds.minY > clamped(clip.bounds.minY) { scrollTo(clip.bounds.minY) }
        } else if clip.bounds.maxY >= text.frame.height - 1 {
            // 端まで来てもまだ続くので、先へ進めるように伸ばす
            setHeight(text.frame.height + clip.bounds.height)
        }
    }

    func textLayoutManager(_ textLayoutManager: NSTextLayoutManager, textLayoutFragmentFor location: any NSTextLocation,
                           in textElement: NSTextElement) -> NSTextLayoutFragment {
        let string = (textElement as? NSTextParagraph)?.attributedString
        let isDivider = (string?.length ?? 0) > 0 && string?.attribute(.postDivider, at: 0, effectiveRange: nil) != nil
        let type = isDivider ? DividerFragment.self : NSTextLayoutFragment.self
        return type.init(textElement: textElement, range: textElement.elementRange)
    }

    // MARK: - 位置

    private func location(_ offset: Int) -> (any NSTextLocation)? {
        layout.textContentManager?.location(layout.documentRange.location, offsetBy: offset)
    }

    private func offset(_ location: any NSTextLocation) -> Int {
        layout.textContentManager!.offset(from: layout.documentRange.location, to: location)
    }

    /// `offset` から始まる段落の最初の行の上端（本文の座標）
    private func lineTop(_ offset: Int) -> CGFloat? {
        guard let location = location(offset), let fragment = layout.textLayoutFragment(for: location),
              let line = fragment.textLineFragments.first
        else { return nil }
        return fragment.layoutFragmentFrame.minY + line.typographicBounds.minY + text.textContainerOrigin.y
    }

    func top(of number: Int) -> CGFloat? {
        ranges[number].flatMap { lineTop($0.location) }
    }

    /// 見出しの行の位置。元のレスを添えていれば、その次の行
    private func headLocation(_ range: NSRange) -> Int {
        var source = NSRange()
        guard text.textStorage!.attribute(.postSource, at: range.location, longestEffectiveRange: &source, in: range) != nil
        else { return range.location }
        return NSMaxRange(source)
    }

    // 読んでいる位置は見出しで測る。添えた行は組み直しで消えることがある
    private func headTop(_ number: Int) -> CGFloat? {
        ranges[number].flatMap { lineTop(headLocation($0)) }
    }

    private func dividerTop() -> CGFloat? {
        guard let number = divider, let at = ranges[number]?.location, let style,
              let top = lineTop(at - PostRenderer.divider(style: style).length)
        else { return nil }
        // 直前のレスの終わりが少し見えるようにする
        return top - 48
    }

    private func clamped(_ y: CGFloat) -> CGFloat {
        min(max(0, y), max(0, text.frame.height - clip.bounds.height))
    }

    /// 画素の間へ送ると、幅が変わったときに AppKit がずらし、読んでいる位置を覚え違える
    private func aligned(_ y: CGFloat) -> CGFloat {
        let scale = view.window?.backingScaleFactor ?? 1
        return (clamped(y) * scale).rounded() / scale
    }

    private func scrollTo(_ y: CGFloat) {
        clip.scroll(to: NSPoint(x: 0, y: aligned(y)))
        scroll.reflectScrolledClipView(clip)
    }

    /// 移る → 画面を配置する → 実際の位置を見て直す。画面に置くまで、移る先は見積もりのことがある
    private func move(to target: () -> CGFloat?) {
        // 移った先より前の基準へ戻さない
        resizeAnchor = nil
        for _ in 0..<5 {
            // TextKit は画面の外の配置を捨てることがある
            if target() == nil { finishLayout() }
            guard let y = target() else { return }
            // 見積もりで低くなった高さに頭を押さえられないよう、今の末尾に合わせてから移る
            if y > clamped(y) { fitHeight() }
            scrollTo(y)
            layout.textViewportLayoutController.layoutViewport()
            fitViewport()
            guard let now = target(), abs(aligned(now) - clip.bounds.minY) >= 0.5 else { return }
        }
    }

    private func fragment(atY y: CGFloat) -> NSTextLayoutFragment? {
        layout.textLayoutFragment(for: CGPoint(x: 1, y: max(0, y - text.textContainerOrigin.y)))
    }

    private func topPost() -> Anchor? {
        let y = clip.bounds.minY
        guard y > 0 else { return nil }
        // 画面はそのままで見積もりだけが変わることがあるので、今の配置ではなく、画面に置いたときの位置で探す
        let at: Int, shown: CGFloat
        if let found = placed.first(where: { $0.top <= y && y < $0.bottom }) {
            (at, shown) = (found.at, found.line)
        } else {
            guard let fragment = fragment(atY: y) else { return nil }
            at = offset(fragment.rangeInElement.location)
            guard let line = lineTop(at) else { return nil }
            shown = line
        }
        // 境目の線が先頭なら、次のレスを基準にする
        let index = firstIndex { NSMaxRange($0) <= at }
        guard index < order.count, case let number = order[index], let range = ranges[number],
              let start = location(min(at, range.location)), let end = location(NSMaxRange(range)),
              let whole = NSTextRange(location: start, end: end) else { return nil }
        let gap = shown - y
        // 画面の上へ続くレスは見出しの配置が捨てられていることがあるので、配置し直して画面の行からの距離で測る
        layout.ensureLayout(for: whole)
        guard let top = headTop(number), let now = lineTop(at) else { return nil }
        // 画素へ丸めた後の距離を測り直すと切り替えのたびに積み重なるので、動いていなければ戻したときの距離を使う
        let distance = gap + top - now
        if let restored, restored.y == y, restored.anchor.number == number, abs(restored.anchor.gap - distance) < 1 {
            return restored.anchor
        }
        return (number, distance)
    }

    private func restore(_ anchor: Anchor?) {
        guard let anchor, ranges[anchor.number] != nil else { return }
        move { [self] in headTop(anchor.number).map { $0 - anchor.gap } }
        restored = (anchor, clip.bounds.minY)
    }

    // MARK: - カード

    struct Card: Equatable {
        let number: Int
        var rect: NSRect
    }

    /// レス1つを囲むカード（本文の座標）
    func cardRect(_ number: Int) -> NSRect? {
        guard let range = ranges[number], let top = top(of: number), let bottom = lineBottom(NSMaxRange(range) - 1)
        else { return nil }
        return cardRect(number, top: top, bottom: bottom)
    }

    private func cardRect(_ number: Int, top: CGFloat, bottom: CGFloat) -> NSRect {
        let indent = indents[number] ?? 0
        return NSRect(x: Self.inset.width - cardPadding.width + indent, y: top - cardPadding.height,
                      width: (text.textContainer?.size.width ?? 0) + cardPadding.width * 2 - indent,
                      height: bottom - top + cardPadding.height * 2)
    }

    // TextKit は後から画面の外の高さを見積もり直して文字を動かすので、画面に置いた断片から取り直す
    private func placeCards() {
        defer { placeReplyButton() }
        var found: [Card] = []
        placed = []
        if !posts.isEmpty, let viewport = layout.textViewportLayoutController.viewportRange {
            let end = offset(viewport.endLocation), origin = text.textContainerOrigin.y
            // 画面の外へ続くレスは、角が見えない所まで伸ばす
            let beyond: CGFloat = 1000
            layout.enumerateTextLayoutFragments(from: viewport.location) { fragment in
                let start = self.offset(fragment.rangeInElement.location)
                guard start < end else { return false }
                let frame = fragment.layoutFragmentFrame.offsetBy(dx: 0, dy: origin)
                if let line = fragment.textLineFragments.first {
                    self.placed.append((start, frame.minY, frame.maxY, frame.minY + line.typographicBounds.minY))
                }
                let index = self.firstIndex { NSMaxRange($0) <= start }
                guard index < self.order.count else { return false }
                let number = self.order[index], range = self.ranges[number]!
                let lines = fragment.textLineFragments.filter { $0.characterRange.length > 0 }
                // 境目の線は、どのレスにも入らない
                guard start >= range.location, let first = lines.first, let last = lines.last else { return true }
                let top = frame.minY + first.typographicBounds.minY, bottom = frame.minY + last.typographicBounds.maxY
                if found.last?.number == number {
                    let rect = found[found.count - 1].rect
                    found[found.count - 1].rect.size.height = bottom + cardPadding.height - rect.minY
                } else {
                    found.append(Card(number: number, rect: self.cardRect(
                        number, top: start > range.location ? top - beyond : top, bottom: bottom)))
                }
                let next = self.offset(fragment.rangeInElement.endLocation)
                if next >= end, next < NSMaxRange(range) { found[found.count - 1].rect.size.height += beyond }
                return true
            }
        }
        guard found != cards else { return }
        cards = found
        // 描画の途中で呼ばれることがあるので、描き直しは後で頼む
        Task { [text] in text.needsDisplay = true }
    }

    /// `offset` の文字がある行の下端
    private func lineBottom(_ offset: Int) -> CGFloat? {
        guard let location = location(offset), let fragment = layout.textLayoutFragment(for: location) else { return nil }
        let relative = offset - self.offset(fragment.rangeInElement.location)
        // 末尾の段落には、文字のない行が後ろに付く
        guard let line = fragment.textLineFragments.last(where: {
            $0.characterRange.length > 0 && $0.characterRange.location <= relative
        }) else { return nil }
        return fragment.layoutFragmentFrame.minY + line.typographicBounds.maxY + text.textContainerOrigin.y
    }

    // 描く範囲にあるカードだけを描く。レスごとのビューは作らない
    private func drawCards(in rect: NSRect) {
        // separatorColor は薄いので、コントラストを上げる設定では濃い色にする
        let border: NSColor = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? .secondaryLabelColor : .separatorColor
        for (index, placed) in cards.enumerated() {
            let number = placed.number, card = placed.rect
            // 縦線はカードの上の間にも引くので、その分だけ広く見る
            guard card.maxY >= rect.minY, card.minY - 12 < rect.maxY else { continue }
            if indents[number] != nil {
                // 1つ前が画面の外なら、カードの間の分だけ上へ引く
                let top = index > 0 ? cards[index - 1].rect.maxY : card.minY - 10
                border.setFill()
                // 段ごとに、親とのつながりを示す線を引く
                var x = Self.inset.width - cardPadding.width + 8
                while x < card.minX - 2 {
                    NSRect(x: x, y: top, width: 1, height: card.maxY - top).fill(using: .sourceOver)
                    x += 20
                }
            }
            let isSelected = number == selectedPost
            let width: CGFloat = isSelected ? 2 : 1
            let path = NSBezierPath(roundedRect: card.insetBy(dx: width / 2, dy: width / 2), xRadius: 10, yRadius: 10)
            NSColor.postCard.setFill()
            path.fill()
            (isSelected ? style?.accentColor ?? .controlAccentColor : border).setStroke()
            path.lineWidth = width
            path.stroke()
            if mine.contains(number) {
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: card, xRadius: 10, yRadius: 10).addClip()
                style?.accentColor.setFill()
                NSRect(x: card.minX, y: card.minY, width: 3, height: card.height).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        }
    }

    // MARK: - 既読

    @objc private func scrolled() {
        closePopover()
        // マウスの下のレスは変わるので、次に動かすまで忘れる
        pointedPost = nil
        scheduleRead()
        media.viewsChanged()
    }

    // MARK: - 画像と動画

    private func connectMedia() {
        media.openURL = { [weak self] in self?.openURL($0) }
        media.openImage = { [weak self] in self?.showViewer($0) }
        // 枠は配置の途中で出入りするので、終わってから1回だけ調べる
        media.viewsChanged = { [weak self] in
            guard let self, media.hasAttachments, mediaUpdate == nil else { return }
            mediaUpdate = Task { [weak self] in
                self?.mediaUpdate = nil
                self?.updateMedia()
            }
        }
    }

    /// 画面の近くの画像だけを持ち、画面の外へ出た動画は止める
    func updateMedia() {
        // 画像のないスレでは何もしない
        guard media.hasAttachments else { return }
        let visible = clip.bounds
        let near = visible.insetBy(dx: 0, dy: -visible.height / 2)
        func frame(_ view: NSView) -> NSRect? {
            view.window == nil || !view.isDescendant(of: text) ? nil : view.convert(view.bounds, to: text)
        }
        // 配置の途中は枠が一瞬外れるので、外れた枠はレスのカードが離れるまで持つ
        func isAway(_ view: MediaView, from area: NSRect) -> Bool {
            if let frame = frame(view) { return !frame.intersects(area) }
            return cardRect(view.key.post)?.intersects(area) != true
        }
        for view in media.allViews {
            if isAway(view, from: near) { view.unload() } else if frame(view) != nil { view.load() }
        }
        if let playing = media.playing, isAway(playing, from: visible) { media.stop() }
    }

    private func showViewer(_ url: URL) {
        guard let content = view.window?.contentView else { return }
        closeViewer()
        closePopover()
        let viewer = MediaViewer(frame: content.bounds, url: url, loader: media.loader,
                                 scale: view.window?.backingScaleFactor ?? 2)
        viewer.close = { [weak self] in self?.closeViewer() }
        content.addSubview(viewer)
        view.window?.makeFirstResponder(viewer)
        self.viewer = viewer
    }

    func closeViewer() {
        guard let viewer else { return }
        viewer.loading?.cancel()
        viewer.removeFromSuperview()
        self.viewer = nil
        view.window?.makeFirstResponder(text)
    }

    func scheduleRead() {
        readTask?.cancel()
        readTask = Task { [weak self, readWait] in
            await readWait()
            // 別のスレに切り替わっていれば、番号を渡さない
            guard !Task.isCancelled, let self, model.thread?.id == shownID, isWindowVisible() else { return }
            if isTree {
                seen.formUnion(visiblePosts())
                model.markRead(upTo: readThrough())
            } else if var number = lastVisiblePost() {
                // 完全に隠したレスは見えないので、直前まで読めば読んだことにする
                while ranges[number + 1] == nil, ngMatched[number + 1] != nil { number += 1 }
                model.markRead(upTo: number)
            }
        }
    }

    // 大きな番号が上にも出るので、既読位置から途切れず見えた所までにする
    private func readThrough() -> Int {
        var read = model.readUpTo
        for post in posts.drop(while: { $0.number <= read }) {
            guard seen.contains(post.number) || ranges[post.number] == nil else { break }
            read = post.number
        }
        return read
    }

    /// 番号の行が画面に見えているレスのうち、最大の番号
    func lastVisiblePost() -> Int? { visiblePosts().max() }

    private func visiblePosts() -> [Int] {
        let visible = readable
        guard visible.height > 0, let first = fragment(atY: visible.minY) else { return [] }
        var found: [Int] = []
        layout.enumerateTextLayoutFragments(from: first.rangeInElement.location) { fragment in
            let origin = self.text.textContainerOrigin.y + fragment.layoutFragmentFrame.minY
            guard origin < visible.maxY else { return false }
            let at = self.offset(fragment.rangeInElement.location)
            if at < self.text.textStorage!.length,
               let number = self.text.textStorage!.attribute(.postNumber, at: at, effectiveRange: nil) as? Int,
               let line = fragment.textLineFragments.first?.typographicBounds,
               origin + line.maxY > visible.minY, origin + line.minY < visible.maxY {
                found.append(number)
            }
            return true
        }
        return found
    }

    // MARK: - 操作

    func select(post: Int) {
        guard ranges[post] != nil else { return }
        if top(of: post) == nil { finishLayout() }
        guard let top = top(of: post) else { return }
        selectedPost = post
        text.needsDisplay = true
        if top < readable.minY || top > readable.maxY - 40 { show(post: post) }
    }

    /// 表示の順で次（1）か前（-1）のレスを選ぶ。選んだレスが画面の外なら、画面の先頭から選び直す
    func selectAdjacent(_ step: Int) {
        let current = selectedPost.flatMap { cardRect($0)?.intersects(readable) == true ? order.firstIndex(of: $0) : nil }
        let next = current.map { $0 + step }
            ?? (visiblePosts().first ?? topPost()?.number).flatMap { order.firstIndex(of: $0) }
        guard let next, order.indices.contains(next) else { return }
        stopFollowing()
        closePopover()
        select(post: order[next])
    }

    /// 見出しを画面の上端の近くにする
    private func show(post: Int) {
        guard ranges[post] != nil else { return }
        stopFollowing()
        move { [self] in top(of: post).map { $0 - Self.margin } }
    }

    var hasNewPosts: Bool { isTree ? firstNew != nil : divider != nil }

    func jumpToFirstUnread() {
        guard isTree else {
            if divider != nil {
                stopFollowing()
                move { [self] in dividerTop() }
            }
            return
        }
        guard let firstNew else { return }
        // 表示の順で次を探すので、全部の位置がいる
        finishLayout()
        // 今の位置より下の次の新着へ。なければ最初へ戻る
        let targets = order.filter { $0 >= firstNew }
        let below = targets.first { number in
            top(of: number).map { clamped($0 - Self.margin) > clip.bounds.minY + 1 } == true
        }
        if let number = below ?? targets.first { show(post: number) }
    }

    /// 最初の新着が見える位置。新着がなければ nil
    private func newTop() -> CGFloat? {
        guard isTree else { return dividerTop() }
        guard let firstNew, let number = order.first(where: { $0 >= firstNew }), let top = top(of: number) else { return nil }
        return top - Self.margin
    }

    /// 選んでいるレスの `>>1` の先を出す
    func showReferences() {
        guard let number = selectedPost, let range = ranges[number] else { return }
        var targets: [ClosedRange<Int>] = []
        var first: NSRange?
        text.textStorage!.enumerateAttribute(.postAnchor, in: range) { value, found, _ in
            guard let value = value as? ClosedRange<Int> else { return }
            targets.append(value)
            first = first ?? found
        }
        guard let first else { return }
        // 選んだ後にスクロールして画面の外にあれば、戻してから出す
        if let rect = rects(first).first, !readable.intersects(rect) {
            stopFollowing()
            move { [self] in rects(first).first.map { $0.minY - Self.margin } }
        }
        showPopover(targets, at: first)
    }

    /// 検索の一致が見えていなければ、そこへ移る
    func reveal(_ range: NSRange) {
        stopFollowing()
        closePopover()
        if let rect = rects(range).first, readable.contains(rect) { return }
        move { [self] in rects(range).first.map { $0.minY - readable.height / 3 } }
    }

    /// 文字の範囲が画面で占める四角（本文の座標）
    func rects(_ range: NSRange) -> [NSRect] {
        guard let start = location(range.location), let end = location(NSMaxRange(range)),
              let textRange = NSTextRange(location: start, end: end)
        else { return [] }
        var rects: [NSRect] = []
        let origin = text.textContainerOrigin
        layout.enumerateTextSegments(in: textRange, type: .standard) { _, rect, _, _ in
            rects.append(rect.offsetBy(dx: origin.x, dy: origin.y))
            return true
        }
        return rects
    }

    // MARK: - アスキーアート

    /// 右クリックした位置のレスの切り替え
    func artMenu(at index: Int) -> [NSMenuItem] {
        // 本文の末尾より下で押したら、最後のレス
        let at = min(index, text.textStorage!.length - 1)
        guard let number = order.last(where: { ranges[$0]!.location <= at }),
              folded[number] == nil, let post = posts.first(where: { $0.number == number })
        else { return [] }
        let item = NSMenuItem(title: "アスキーアートとして表示", action: #selector(toggleArt(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = number
        item.state = art[number] ?? PostRenderer.isArt(post) ? .on : .off
        return [item]
    }

    @objc private func toggleArt(_ item: NSMenuItem) {
        guard let number = item.representedObject as? Int else { return }
        art[number] = item.state != .on
        redraw()
    }

    // MARK: - リンクとポップアップ

    func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
        let attributes = text.textStorage!.attributes(at: charIndex, effectiveRange: nil)
        if let number = attributes[.postReveal] as? Int {
            reveal(number)
        } else if let anchor = attributes[.postAnchor] as? ClosedRange<Int> {
            show(post: anchor.lowerBound)
        } else if let thread = attributes[.postThread] as? ThreadLink {
            Task.immediate { await model.open(thread) }
        } else if let url = attributes[.postLink] as? URL, ["http", "https"].contains(url.scheme?.lowercased()) {
            openURL(url)
        }
        return true
    }

    private func threadLink(at point: NSPoint) -> ThreadLink? {
        let index = text.characterIndexForInsertion(at: point)
        for at in [index, index - 1] where at >= 0 && at < text.textStorage!.length {
            var range = NSRange()
            if let link = text.textStorage!.attribute(.postThread, at: at, effectiveRange: &range) as? ThreadLink,
               rects(range).contains(where: { $0.contains(point) }) { return link }
        }
        return nil
    }

    private func openInNewTab(_ link: ThreadLink) {
        Task.immediate { await model.open(link, newTab: true) }
    }

    @objc private func openLinkInNewTab(_ item: NSMenuItem) {
        if let link = item.representedObject as? ThreadLink { openInNewTab(link) }
    }

    override func mouseMoved(with event: NSEvent) {
        hover(at: text.convert(event.locationInWindow, from: nil))
    }

    override func mouseExited(with event: NSEvent) {
        pointedPost = nil
        if hovered != nil { closePopover() }
    }

    func hover(at point: NSPoint) {
        // 欄の後ろに隠れた `>>1` には反応しない
        if covered > 0, point.y >= readable.maxY { return pointedPost = nil }
        pointedPost = cards.first { $0.rect.contains(point) }?.number
        let index = text.characterIndexForInsertion(at: point)
        for at in [index, index - 1] where at >= 0 && at < text.textStorage!.length {
            var range = NSRange()
            guard let anchor = text.textStorage!.attribute(.postAnchor, at: at, effectiveRange: &range) as? ClosedRange<Int>,
                  rects(range).contains(where: { $0.contains(point) })
            else { continue }
            if hovered != range {
                showPopover([anchor], at: range)
                hovered = popover == nil ? nil : range
            }
            return
        }
        if hovered != nil { closePopover() }
    }

    private func showPopover(_ targets: [ClosedRange<Int>], at range: NSRange) {
        closePopover()
        guard let style, let anchor = rects(range).first else { return }
        // 範囲は大きな数も書けるので、あるレスの側から数える
        let found = posts.filter { post in targets.contains { $0.contains(post.number) } }
        guard !found.isEmpty else { return }
        let line = view.convert(anchor, from: text)
        var area = view.convert(scroll.bounds, from: scroll)
        area.origin.y += covered
        area.size.height -= covered
        let popover = PostPopover(posts: found, style: style, mine: mine, ng: folded,
                                  width: min(420, area.width - 16), art: art)
        let below = line.minY - area.minY - 12, above = area.maxY - line.maxY - 12
        let wanted = min(popover.fittingHeight, area.height * 0.6)
        // 下に入らず、上のほうが広ければ上に出す。元の行は隠さない
        let isBelow = wanted <= below || below >= above
        let height = min(wanted, isBelow ? below : above)
        popover.frame = NSRect(x: max(area.minX + 8, min(line.minX, area.maxX - popover.frame.width - 8)),
                               y: isBelow ? line.minY - 6 - height : line.maxY + 6,
                               width: popover.frame.width, height: height)
        view.addSubview(popover)
        self.popover = popover
        escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53, event.window === self?.view.window else { return event }
            self?.closePopover()
            return nil
        }
    }

    func closePopover() {
        hovered = nil
        popover?.removeFromSuperview()
        popover = nil
        if let escMonitor { NSEvent.removeMonitor(escMonitor) }
        escMonitor = nil
    }

    // MARK: - NG

    /// 今、畳むか隠しているレス
    private var folded: [Int: NGEntry.Kind] { ngMatched.filter { !revealed.contains($0.key) } }

    /// 基準のレスが消えるなら、次（なければ前）の残るレスを今の位置のまま基準にする
    private func kept(_ anchor: Anchor) -> Anchor {
        guard folded[anchor.number] != nil else { return anchor }
        // 畳むと短くなるので、上へ続いていた分は戻さない
        guard hidesNG else { return (anchor.number, anchor.gap < 0 ? Self.margin : anchor.gap) }
        guard let index = order.firstIndex(of: anchor.number),
              let next = (Array(order[index...]) + order[..<index].reversed()).first(where: { folded[$0] == nil }),
              let top = headTop(next)
        else { return anchor }
        return (next, top - clip.bounds.minY)
    }

    /// 覚えた位置を、今の NG に合わせる
    private func resumed(_ anchor: Anchor) -> Anchor? {
        if ranges[anchor.number] != nil {
            // 畳むと短くなるので、1行より先を見ていたら頭に合わせる
            guard folded[anchor.number] != nil, let style,
                  -anchor.gap > NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: style.fontSize))
            else { return anchor }
            return (anchor.number, Self.margin)
        }
        guard folded[anchor.number] != nil else { return nil }
        // ツリーは番号順でないので、隠す前の並びで次を探す
        let all = isTree ? ReplyTree.arrange(posts) { PostBody.parse($0.rawBody) }.map(\.post.number) : posts.map(\.number)
        guard let index = all.firstIndex(of: anchor.number),
              let next = all[index...].first(where: { ranges[$0] != nil }) ?? all[..<index].last(where: { ranges[$0] != nil })
        else { return nil }
        return (next, anchor.gap < 0 ? Self.margin : anchor.gap)
    }

    private func reveal(_ number: Int) {
        revealed.insert(number)
        redraw()
        scheduleRead()
    }

    /// 返信の2項目と区切りの後
    private func afterReply(_ menu: NSMenu) -> Int {
        menu.items.first?.action == #selector(replyFromMenu(_:)) ? 3 : 0
    }

    private func addNGItems(to menu: NSMenu, at point: NSPoint, selected: NSRange) {
        var entries: [(String, NGEntry)] = []
        if let number = cards.first(where: { $0.rect.contains(point) })?.number,
           let post = posts.first(where: { $0.number == number }) {
            if let id = post.id { entries.append(("この ID を NG にする", NGEntry(.id, id))) }
            entries.append(("この名前を NG にする", NGEntry(.name, post.name)))
        }
        if let word = selectedWord(selected) { entries.append(("選んだ文字を NG にする", NGEntry(.word, word))) }
        entries.removeAll { $0.1.isBlank || ngEntries.contains($0.1) }
        guard !entries.isEmpty else { return }
        let at = afterReply(menu)
        menu.insertItem(.separator(), at: at)
        for (title, entry) in entries.reversed() {
            let item = NSMenuItem(title: title, action: #selector(addNG(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry
            menu.insertItem(item, at: at)
        }
    }

    /// 選んでいる範囲が、1つのレスの本文の中に収まるときだけ
    private func selectedWord(_ range: NSRange) -> String? {
        let string = text.textStorage!.string as NSString
        guard range.length > 0, NSMaxRange(range) <= string.length,
              let number = order.first(where: { NSLocationInRange(range.location, ranges[$0]!) }),
              folded[number] == nil, let post = ranges[number],
              NSMaxRange(range) <= NSMaxRange(post),
              // 見出しより後が本文
              range.location >= NSMaxRange(string.lineRange(for: NSRange(location: headLocation(post), length: 0)))
        else { return nil }
        return string.substring(with: range).replacing("\u{FFFC}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @objc private func addNG(_ item: NSMenuItem) {
        guard let entry = item.representedObject as? NGEntry else { return }
        Task { await model.addNG(entry, confirm: confirm) }
    }

    // MARK: - VoiceOver

    func rotor(_ rotor: NSAccessibilityCustomRotor,
               resultFor parameters: NSAccessibilityCustomRotor.SearchParameters) -> NSAccessibilityCustomRotor.ItemResult? {
        let current = parameters.currentItem.map(\.targetRange).flatMap { $0.location == NSNotFound ? nil : $0.location }
        let index = parameters.searchDirection == .next
            ? current.map { at in firstIndex { $0.location <= at } } ?? 0
            : (current.map { at in firstIndex { $0.location < at } } ?? order.count) - 1
        guard order.indices.contains(index), let next = ranges[order[index]] else { return nil }
        let result = NSAccessibilityCustomRotor.ItemResult(targetElement: text)
        result.targetRange = next
        result.customLabel = (text.string as NSString).substring(with: (text.string as NSString)
            .paragraphRange(for: NSRange(location: headLocation(next), length: 0)))
            .trimmingCharacters(in: .newlines)
        return result
    }

    // MARK: - 知らせ

    @objc private func retry() {
        Task { await model.retry() }
    }

    @objc private func closeNotice() {
        model.dismissNotice()
    }
}
