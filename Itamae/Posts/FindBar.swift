import AppKit

extension NSAttributedString.Key {
    /// スレ内の検索で探す文字（名前、ID、本文）
    static let postSearch = NSAttributedString.Key("itamaeSearch")
}

/// スレ内の検索の欄。一致の位置もここで持つ。
/// 標準の検索バーは全角と半角を同じにできず、日時や番号も探すので使わない
final class FindBar: NSStackView, NSSearchFieldDelegate {
    /// 組み直しで本文での位置がずれるので、レスの中の位置で持つ
    private struct Match: Equatable {
        let post, offset, length: Int
    }

    let field = NSSearchField()
    let count = NSTextField(labelWithString: "")
    weak var posts: PostsViewController?
    private var matches: [Match] = []
    private var current = 0

    init() {
        super.init(frame: .zero)
        field.placeholderString = "スレ内を検索"
        field.setAccessibilityLabel("スレ内を検索")
        field.delegate = self
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        count.textColor = .secondaryLabelColor
        func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
            let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!,
                                  target: self, action: action)
            button.isBordered = false
            button.toolTip = label
            return button
        }
        setViews([field, count, button("chevron.up", "前を検索", #selector(previous)),
                  button("chevron.down", "次を検索", #selector(next as () -> Void)),
                  button("xmark", "検索を閉じる", #selector(close))], in: .leading)
        edgeInsets = NSEdgeInsets(top: 0, left: 28, bottom: 0, right: 12)
        // 横並びの NSStackView は上下の edgeInsets を守らず、欄の上端がツールバーの境目に接する
        field.topAnchor.constraint(equalTo: topAnchor, constant: 8).isActive = true
        field.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6).isActive = true
        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    func open() {
        guard let posts, posts.canFollow else { return }
        if isHidden {
            isHidden = false
            posts.view.layoutSubtreeIfNeeded()
            search()
        }
        window?.makeFirstResponder(field)
        field.selectText(nil)
    }

    @objc func close() {
        guard !isHidden else { return }
        // 欄で入力していたときだけ、本文へ戻す
        if field.currentEditor() != nil { window?.makeFirstResponder(posts?.text) }
        isHidden = true
        matches = []
        count.stringValue = ""
        posts?.text.needsDisplay = true
    }

    /// 言葉が変わった。画面の先頭のレスから後で最初の一致へ移る
    func search() {
        guard let posts else { return }
        matches = found()
        let top = posts.cards.first.flatMap { posts.order.firstIndex(of: $0.number) } ?? 0
        current = first(from: top)
        update()
        reveal()
    }

    /// 本文が変わった。今の一致を保ち、画面は動かさない
    func refresh() {
        guard !isHidden, let posts else { return }
        let old = matches.indices.contains(current) ? matches[current] : nil
        matches = found()
        current = old.flatMap { old in
            // レスごと隠れたら、番号が後の最初の一致
            matches.firstIndex(of: old) ?? posts.order.firstIndex(of: old.post).map(first)
                ?? matches.indices.filter { matches[$0].post > old.post }.min { matches[$0].post < matches[$1].post }
        } ?? 0
        update()
    }

    func step(_ step: Int) {
        // 閉じていれば、開くだけで最初の一致へ移る
        guard !isHidden else {
            open()
            return reveal()
        }
        guard !matches.isEmpty else { return }
        current = (current + step + matches.count) % matches.count
        update()
        reveal()
    }

    @objc private func previous() { step(-1) }

    @objc private func next() { step(1) }

    private func found() -> [Match] {
        let query = field.stringValue.precomposedStringWithCompatibilityMapping
        guard let posts, let storage = posts.text.textStorage, !query.isEmpty else { return [] }
        let string = storage.string as NSString
        var found: [Match] = []
        for number in posts.order {
            guard let post = posts.ranges[number] else { continue }
            storage.enumerateAttribute(.postSearch, in: post) { value, run, _ in
                guard value != nil else { return }
                // `.widthInsensitive` は半角カナの濁点を合わせないので、1文字ずつそろえた写しを探す
                var folded = "", origins: [Int] = []
                string.enumerateSubstrings(in: run, options: .byComposedCharacterSequences) { character, range, _, _ in
                    let same = character!.precomposedStringWithCompatibilityMapping
                    folded += same
                    origins += repeatElement(range.location, count: same.utf16.count)
                }
                let copy = folded as NSString
                var rest = NSRange(location: 0, length: copy.length)
                while true {
                    let match = copy.range(of: query, options: [.caseInsensitive, .widthInsensitive], range: rest)
                    guard match.length > 0 else { break }
                    let start = origins[match.location]
                    let end = NSMaxRange(string.rangeOfComposedCharacterSequence(at: origins[NSMaxRange(match) - 1]))
                    found.append(Match(post: number, offset: start - post.location, length: end - start))
                    rest = NSRange(location: NSMaxRange(match), length: copy.length - NSMaxRange(match))
                }
            }
        }
        return found
    }

    /// 表示の順で `index` 番目のレスから後の、最初の一致。なければ最初へ戻る
    private func first(from index: Int) -> Int {
        guard let posts else { return 0 }
        let later = Set(posts.order.dropFirst(index))
        return matches.firstIndex { later.contains($0.post) } ?? 0
    }

    private func update() {
        count.stringValue = field.stringValue.isEmpty ? ""
            : matches.isEmpty ? "0件" : "\(current + 1)/\(matches.count)"
        posts?.text.needsDisplay = true
    }

    private func range(_ match: Match) -> NSRange? {
        posts?.ranges[match.post].map { NSRange(location: $0.location + match.offset, length: match.length) }
    }

    private func reveal() {
        guard let posts, matches.indices.contains(current), let range = range(matches[current]) else { return }
        posts.reveal(range)
    }

    /// 画面に出ているレスの一致にだけ色を付ける。本文の属性を変えると配置し直しで位置がずれる
    func drawHighlights(in dirty: NSRect) {
        guard !isHidden, let posts else { return }
        let shown = Set(posts.cards.map(\.number))
        for (index, match) in matches.enumerated() where shown.contains(match.post) {
            guard let range = range(match) else { continue }
            (index == current ? NSColor.systemOrange.withAlphaComponent(0.6)
                              : NSColor.systemYellow.withAlphaComponent(0.35)).setFill()
            for rect in posts.rects(range) where rect.intersects(dirty) {
                NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
            }
        }
    }

    // MARK: - 入力欄

    func controlTextDidChange(_ obj: Notification) { search() }

    // 変換中の Return と Esc は、入力の仕組みが先に使う
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): step(1)
        case #selector(NSResponder.cancelOperation(_:)): close()
        default: return false
        }
        return true
    }
}
