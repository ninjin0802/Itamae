import AppKit
import AVKit
import ItamaeCore
import WebKit

let cardPadding = NSSize(width: 16, height: 12)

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
final class ReplyButton: NSButton {
    override func draw(_ dirtyRect: NSRect) {
        NSColor.postCard.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        super.draw(dirtyRect)
    }
}

/// 段のあるマウスのホイールは live scroll の通知が来ないことがあるので、ここで受ける
final class PostScrollView: NSScrollView {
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
final class DividerFragment: NSTextLayoutFragment {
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
