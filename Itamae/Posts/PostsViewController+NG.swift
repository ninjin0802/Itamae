import AppKit
import ItamaeCore

extension PostsViewController {
    // MARK: - NG

    /// 今、畳むか隠しているレス
    var folded: [Int: NGEntry.Kind] { ngMatched.filter { !revealed.contains($0.key) } }

    /// 基準のレスが消えるなら、次（なければ前）の残るレスを今の位置のまま基準にする
    func kept(_ anchor: Anchor) -> Anchor {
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
    func resumed(_ anchor: Anchor) -> Anchor? {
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

    func reveal(_ number: Int) {
        revealed.insert(number)
        redraw()
        scheduleRead()
    }

    /// 返信の2項目と区切りの後
    func afterReply(_ menu: NSMenu) -> Int {
        menu.items.first?.action == #selector(replyFromMenu(_:)) ? 3 : 0
    }

    func addNGItems(to menu: NSMenu, at point: NSPoint, selected: NSRange) {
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
}
