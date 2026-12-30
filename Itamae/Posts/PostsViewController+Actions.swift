import AppKit
import ItamaeCore

extension PostsViewController {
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
    func show(post: Int) {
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
    func newTop() -> CGFloat? {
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

    @objc func retry() {
        Task { await model.retry() }
    }

    @objc func closeNotice() {
        model.dismissNotice()
    }
}
