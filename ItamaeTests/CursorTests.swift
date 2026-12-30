import AppKit
import AVKit
import Testing
@testable import Itamae

// イベントは作って直接渡すので、本物のマウスも窓も動かさない
@MainActor struct CursorTests {
    private func shown() async throws -> Screen {
        let s = Screen()
        await s.transport.set(datURL(viewA), dat(30) { "本文\($0) &gt;&gt;1<br>https://example.com/a.jpg" })
        try await s.open(viewA, count: 30)
        s.window.layoutIfNeeded()
        return s
    }

    /// 直前のカーソルを `before` にしてから、本文にイベントを渡す
    private func cursor(_ s: Screen, _ type: NSEvent.EventType, _ view: NSView, _ point: NSPoint,
                        before: NSCursor = .crosshair) throws -> NSCursor {
        let location = view.convert(point, to: nil)
        before.set()
        if type == .mouseMoved {
            s.controller.text.mouseMoved(with: try #require(NSEvent.mouseEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0)))
        } else {
            s.controller.text.cursorUpdate(with: try #require(NSEvent.enterExitEvent(
                with: type, location: location, modifierFlags: [], timestamp: 0, windowNumber: s.window.windowNumber,
                context: nil, eventNumber: 0, trackingNumber: 0, userData: nil)))
        }
        return NSCursor.current
    }

    private func middle(_ view: NSView) -> NSPoint { NSPoint(x: view.bounds.midX, y: view.bounds.midY) }

    private func inText(_ s: Screen, _ found: String) throws -> NSPoint {
        let rect = try #require(s.controller.rects((s.string as NSString).range(of: found)).first)
        return NSPoint(x: rect.minX + 4, y: rect.midY)
    }

    @Test(arguments: [NSEvent.EventType.mouseMoved, .cursorUpdate])
    func 返信ボタンの上は矢印で本文へ戻ると縦棒(type: NSEvent.EventType) async throws {
        let s = try await shown(); defer { s.clean() }
        let text = s.controller.text, button = s.controller.replyButton
        let card = try #require(s.controller.cardRect(1))
        s.controller.hover(at: NSPoint(x: card.midX, y: card.minY + 2))
        #expect(!button.isHidden)
        #expect(try cursor(s, type, button, middle(button)) === NSCursor.arrow)
        #expect(try cursor(s, type, text, inText(s, "本文1"), before: .arrow) === NSCursor.iBeam)
        #expect(try cursor(s, type, text, inText(s, "example.com"), before: .arrow) === NSCursor.pointingHand)
    }

    @Test(arguments: [NSEvent.EventType.mouseMoved, .cursorUpdate])
    func 列の境目と列の外では矢印にしない(type: NSEvent.EventType) async throws {
        let s = try await shown(); defer { s.clean() }
        let split = NSSplitViewController()
        let side = NSViewController()
        side.view = NSView()
        split.addSplitViewItem(NSSplitViewItem(viewController: side))
        split.addSplitViewItem(NSSplitViewItem(viewController: s.controller))
        side.view.widthAnchor.constraint(equalToConstant: 150).isActive = true
        s.window.contentViewController = split
        s.window.setContentSize(NSSize(width: 800, height: 500))
        s.window.layoutIfNeeded()
        let text = s.controller.text
        s.window.makeFirstResponder(text)
        // 境目をつかめる幅は本文の上にかぶり、そこでは祖先の NSSplitView に当たる
        let edge = NSPoint(x: 1, y: text.visibleRect.midY)
        #expect(s.window.contentView?.superview?.hitTest(text.convert(edge, to: nil)) === split.splitView)
        for (view, point) in [(text as NSView, edge), (side.view, middle(side.view))] {
            let after = try cursor(s, type, view, point)
            // cursorUpdate は NSTextView の今までの動きに任せるので、矢印でないことだけを見る
            #expect(after !== NSCursor.arrow)
            if type == .mouseMoved { #expect(after === NSCursor.crosshair) }
        }
    }

    @Test(arguments: [NSEvent.EventType.mouseMoved, .cursorUpdate])
    func 本文に重なる物の上で縦棒にしない(type: NSEvent.EventType) async throws {
        let s = try await shown(); defer { s.clean() }
        let text = s.controller.text
        // 画面の外の画像は当たり判定がないので、見えている物を選ぶ（順は決まっていない）
        let media = try #require(s.controller.media.allViews.first {
            $0.isDescendant(of: text) && text.visibleRect.contains($0.convert(middle($0), to: text))
        })
        #expect(try cursor(s, type, media, middle(media)) === NSCursor.pointingHand)
        let player = AVPlayerView(frame: media.bounds)
        player.player = AVPlayer()
        media.addSubview(player)
        #expect(try cursor(s, type, player, middle(player)) === NSCursor.crosshair)
        player.removeFromSuperview()

        s.controller.hover(at: try inText(s, ">>1"))
        let popover = try #require(s.controller.popover)
        #expect(try cursor(s, type, popover, middle(popover)) === NSCursor.arrow)
        s.controller.closePopover()

        s.controller.media.openImage(try #require(URL(string: "https://example.com/a.jpg")))
        let viewer = try #require(s.controller.viewer)
        #expect(try cursor(s, type, viewer, middle(viewer)) === NSCursor.arrow)
        s.controller.closeViewer()

        s.controller.openCompose()
        s.window.layoutIfNeeded()
        let composer = s.controller.composer
        #expect(try cursor(s, type, composer.view, NSPoint(x: 4, y: 4)) === NSCursor.arrow)
        #expect(try cursor(s, type, composer.body, NSPoint(x: 20, y: composer.body.bounds.midY)) === NSCursor.iBeam)
    }
}
