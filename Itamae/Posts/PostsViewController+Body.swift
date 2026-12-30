import AppKit
import ItamaeCore

extension PostsViewController {
    // MARK: - 本文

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

    func show(_ state: State) {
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
    func redraw() {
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

    @objc func liveScrollStarted() {
        resizeAnchor = nil
        if isAnimating {
            isAnimating = false
            stopAnimation(scroll)
        }
        liveBaseline = clamped(clip.bounds.minY)
    }

    // 跳ね返りと、見積もり直しで下端が縮むのは、上への操作にしない
    @objc func liveScrolled() {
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
    func endTop() -> CGFloat? {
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

    var textWidth: CGFloat { text.textContainer?.size.width ?? 0 }

    var indentLimit: CGFloat { PostRenderer.indent(depth: .max, width: textWidth) }

    /// 本文の全体を今の順で組み直す
    func rebuild() {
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
    func firstIndex(after isBefore: (NSRange) -> Bool) -> Int {
        var low = 0, high = order.count
        while low < high {
            let middle = (low + high) / 2
            if isBefore(ranges[order[middle]]!) { low = middle + 1 } else { high = middle }
        }
        return low
    }

    // TextKit 2 は画面外の高さが見積もりなので、全体を配置して位置を確かなものにする
    func finishLayout() {
        layout.ensureLayout(for: layout.documentRange)
        fitHeight()
        text.needsDisplay = true
        media.viewsChanged()
    }

    // sizeToFit は内容が増えても高さが追いつかないことがある
    @objc func fitHeight() {
        setHeight((order.last.flatMap(cardRect).map { $0.maxY + Self.inset.height }
                   ?? layout.usageBoundsForTextContainer.maxY + Self.inset.height * 2) + covered)
    }

    private func setHeight(_ height: CGFloat) {
        // 半端な高さは後で画素に合わせて直され、そのたびに読んでいた位置がずれる
        let height = max(ceil(height), clip.bounds.height)
        if height != text.frame.height { text.setFrameSize(NSSize(width: text.frame.width, height: height)) }
    }

    // TextKit の見積もりが変わると文字が縮んだり伸びたりするので、画面に置いた実際の下端に高さを合わせる
    func fitViewport() {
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
}
