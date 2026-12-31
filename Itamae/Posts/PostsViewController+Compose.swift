import AppKit
import ItamaeCore

extension PostsViewController {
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
        if let id = model.thread?.id { model.dismissPost(id) }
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

    @objc func replyClicked() { reply(to: replyButton.tag) }

    @objc func replyFromMenu(_ sender: NSMenuItem) {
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

    func placeReplyButton() {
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

    func setCompose(open: Bool) {
        closePopover()
        composer.view.isHidden = !open
        if !open { coverChanged() }
    }

    /// 欄の後ろを除いた、読める範囲（本文の座標）
    var readable: NSRect {
        var rect = clip.bounds
        rect.size.height = max(0, rect.height - covered)
        return rect
    }

    /// 本文の下に欄の分の空きを足す。末尾を見ていれば末尾のまま、途中なら読んでいる位置を動かさない
    func coverChanged() {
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
}
