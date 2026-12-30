import AppKit
import ItamaeCore

extension PostsViewController {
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

    func threadLink(at point: NSPoint) -> ThreadLink? {
        let index = text.characterIndexForInsertion(at: point)
        for at in [index, index - 1] where at >= 0 && at < text.textStorage!.length {
            var range = NSRange()
            if let link = text.textStorage!.attribute(.postThread, at: at, effectiveRange: &range) as? ThreadLink,
               rects(range).contains(where: { $0.contains(point) }) { return link }
        }
        return nil
    }

    func openInNewTab(_ link: ThreadLink) {
        Task.immediate { await model.open(link, newTab: true) }
    }

    @objc func openLinkInNewTab(_ item: NSMenuItem) {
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

    func showPopover(_ targets: [ClosedRange<Int>], at range: NSRange) {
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
}
