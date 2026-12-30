import AppKit

extension PostsViewController {
    // MARK: - 位置

    func location(_ offset: Int) -> (any NSTextLocation)? {
        layout.textContentManager?.location(layout.documentRange.location, offsetBy: offset)
    }

    func offset(_ location: any NSTextLocation) -> Int {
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
    func headLocation(_ range: NSRange) -> Int {
        var source = NSRange()
        guard text.textStorage!.attribute(.postSource, at: range.location, longestEffectiveRange: &source, in: range) != nil
        else { return range.location }
        return NSMaxRange(source)
    }

    // 読んでいる位置は見出しで測る。添えた行は組み直しで消えることがある
    func headTop(_ number: Int) -> CGFloat? {
        ranges[number].flatMap { lineTop(headLocation($0)) }
    }

    func dividerTop() -> CGFloat? {
        guard let number = divider, let at = ranges[number]?.location, let style,
              let top = lineTop(at - PostRenderer.divider(style: style).length)
        else { return nil }
        // 直前のレスの終わりが少し見えるようにする
        return top - 48
    }

    func clamped(_ y: CGFloat) -> CGFloat {
        min(max(0, y), max(0, text.frame.height - clip.bounds.height))
    }

    /// 画素の間へ送ると、幅が変わったときに AppKit がずらし、読んでいる位置を覚え違える
    private func aligned(_ y: CGFloat) -> CGFloat {
        let scale = view.window?.backingScaleFactor ?? 1
        return (clamped(y) * scale).rounded() / scale
    }

    func scrollTo(_ y: CGFloat) {
        clip.scroll(to: NSPoint(x: 0, y: aligned(y)))
        scroll.reflectScrolledClipView(clip)
    }

    /// 移る → 画面を配置する → 実際の位置を見て直す。画面に置くまで、移る先は見積もりのことがある
    func move(to target: () -> CGFloat?) {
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

    func fragment(atY y: CGFloat) -> NSTextLayoutFragment? {
        layout.textLayoutFragment(for: CGPoint(x: 1, y: max(0, y - text.textContainerOrigin.y)))
    }

    func topPost() -> Anchor? {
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

    func restore(_ anchor: Anchor?) {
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
    func placeCards() {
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
    func drawCards(in rect: NSRect) {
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
}
