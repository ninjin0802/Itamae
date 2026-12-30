import AppKit
import ItamaeCore

extension PostsViewController {
    // MARK: - 既読

    @objc func scrolled() {
        closePopover()
        // マウスの下のレスは変わるので、次に動かすまで忘れる
        pointedPost = nil
        scheduleRead()
        media.viewsChanged()
    }

    // MARK: - 画像と動画

    func connectMedia() {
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

    func visiblePosts() -> [Int] {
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
}
