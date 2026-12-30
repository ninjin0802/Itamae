import AppKit
import ItamaeCore
import Observation

/// タブ1つ。押すと選び、横へドラッグして離すと並びを変える
final class TabItem: NSView {
    let title: String
    let isSelected: Bool
    let close: NSButton
    var select: () -> Void = {}
    /// 離した所（タブの列の座標）
    var drop: (NSPoint) -> Void = { _ in }
    private var pressedAt: NSPoint?

    init(title: String, isSelected: Bool, isGone: Bool) {
        self.title = title
        self.isSelected = isSelected
        close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "閉じる")!,
                         target: nil, action: nil)
        super.init(frame: .zero)
        close.isBordered = false
        close.controlSize = .small
        close.setAccessibilityLabel("\(title)を閉じる")
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: isSelected ? .semibold : .regular)
        label.textColor = isSelected ? .labelColor : .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [label, close]
        if isGone {
            let mark = NSTextField(labelWithString: "過去ログ")
            mark.font = .systemFont(ofSize: 10)
            mark.textColor = .secondaryLabelColor
            views.insert(mark, at: 1)
        }
        // 広がるのは題名だけ。同じ強さだと×や印が広がって、×が真ん中に出ることがある
        views.dropFirst().forEach { $0.setContentHuggingPriority(.required, for: .horizontal) }
        let stack = NSStackView(views: views)
        stack.spacing = 4
        // 題名を広げて、×を右端に置く
        stack.distribution = .fill
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 24),
        ])
        toolTip = title
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityLabel(isGone ? "\(title)、過去ログ" : title)
        setAccessibilityValue(isSelected)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func draw(_ dirtyRect: NSRect) {
        (isSelected ? NSColor.tertiaryLabelColor : .quaternaryLabelColor).withAlphaComponent(isSelected ? 0.25 : 0.08).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    // 題名の文字の上でも、このビューが押されたことにする
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === close || hit == nil ? hit : self
    }

    override func mouseDown(with event: NSEvent) { pressedAt = event.locationInWindow }

    override func mouseUp(with event: NSEvent) {
        guard let pressedAt else { return }
        self.pressedAt = nil
        // 少しの手ぶれは、押しただけとみなす
        if abs(event.locationInWindow.x - pressedAt.x) < 5 { return select() }
        if let strip = superview { drop(strip.convert(event.locationInWindow, from: nil)) }
    }

    override func accessibilityPerformPress() -> Bool {
        select()
        return true
    }
}

/// レスの列の上のタブ。タブがなければ出さない
final class TabBar: NSView {
    private struct State: Equatable, Sendable {
        let titles: [String]
        let gone: [Bool]
        let selected: Int
    }

    private let model: AppModel
    private let strip = NSStackView()
    private let scroll = NSScrollView()
    /// 横へ送る範囲の外に置き、タブが多くても見えるようにする
    let add = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "新しいタブ")!,
                       target: nil, action: nil)
    private var shown: State?
    var items: [TabItem] { strip.arrangedSubviews.compactMap { $0 as? TabItem } }

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        strip.spacing = 4
        strip.distribution = .fillEqually
        strip.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = strip
        scroll.drawsBackground = false
        scroll.verticalScrollElasticity = .none
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        add.isBordered = false
        add.setAccessibilityLabel("新しいタブ")
        add.toolTip = "新しいタブ（\(Command.newTab.initial.display)）"
        add.target = self
        add.action = #selector(addTab)
        add.translatesAutoresizingMaskIntoConstraints = false
        addSubview(add)
        // 幅が足りる間は列いっぱいに分け、足りなければ 110 pt ずつにして横へ送る
        let fill = strip.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        fill.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: add.leadingAnchor, constant: -4),
            add.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            add.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            add.widthAnchor.constraint(equalToConstant: 24),
            scroll.heightAnchor.constraint(equalToConstant: 24),
            strip.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            strip.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            strip.widthAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.widthAnchor),
            fill,
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.tabGroup)
        setAccessibilityLabel("タブ")
        isHidden = true
        Task { [weak self, model] in
            for await state in Observations({
                State(titles: model.tabs.map { tab in
                          if !tab.title.isEmpty { return tab.title }
                          return tab.id.map(model.isLoading) == true ? "読み込み中…" : "（題名なし）"
                      },
                      gone: model.tabs.map { $0.id.map(model.isGone) ?? false }, selected: model.tabIndex)
            }) {
                self?.render(state)
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    private func render(_ state: State) {
        guard state != shown else { return }
        shown = state
        isHidden = state.titles.isEmpty
        items.forEach { $0.removeFromSuperview() }
        for (index, title) in state.titles.enumerated() {
            let item = TabItem(title: title, isSelected: index == state.selected, isGone: state.gone[index])
            item.select = { [weak model] in Task.immediate { await model?.selectTab(index) } }
            item.drop = { [weak self] in self?.move(index, to: $0.x) }
            item.close.target = self
            item.close.action = #selector(closeTab(_:))
            item.close.tag = index
            strip.addArrangedSubview(item)
            item.widthAnchor.constraint(greaterThanOrEqualToConstant: 110).isActive = true
        }
        layoutSubtreeIfNeeded()
        if items.indices.contains(state.selected) { items[state.selected].scrollToVisible(items[state.selected].bounds) }
    }

    private func move(_ index: Int, to x: CGFloat) {
        model.moveTab(from: index, to: items.firstIndex { x < $0.frame.maxX } ?? items.count - 1)
    }

    @objc private func addTab() { model.newTab() }

    @objc private func closeTab(_ sender: NSButton) {
        let index = sender.tag
        Task.immediate { await model.closeTab(index) }
    }
}
