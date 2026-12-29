import AppKit

/// スレ一覧とレスの分割。部品は作り直さず、向きと順だけを変える
final class ContentSplitViewController: NSSplitViewController {
    private static let widthKey = "ThreadListWidth", heightKey = "ThreadListHeight"

    private let threads: NSSplitViewItem
    /// nil は覚えない（いたまえを削除した後）
    private var defaults: UserDefaults?
    /// nil は並べ替えの途中で、その間の大きさは覚えない
    private(set) var position: Preferences.ThreadListPosition?

    init(threads: NSViewController, posts: NSViewController, defaults: UserDefaults) {
        self.threads = NSSplitViewItem(contentListWithViewController: threads)
        self.defaults = defaults
        super.init(nibName: nil, bundle: nil)
        splitViewItems = [NSSplitViewItem(viewController: posts)]
        NotificationCenter.default.addObserver(self, selector: #selector(resized),
                                               name: NSSplitView.didResizeSubviewsNotification, object: splitView)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    func forget() { defaults = nil }

    /// 前の版の幅は、まだ覚えていないときだけ使う
    func inherit(width: CGFloat) {
        if defaults?.object(forKey: Self.widthKey) == nil { defaults?.set(width, forKey: Self.widthKey) }
    }

    func arrange(_ new: Preferences.ThreadListPosition) {
        guard new != position, let posts = splitViewItems.first(where: { $0 !== threads }) else { return }
        position = nil
        let responder = view.window?.firstResponder
        let hadFocus = (responder as? NSView)?.isDescendant(of: threads.viewController.view) == true
        // レスは外さない。外すと書き込み欄の変換中の文字が確定する
        if splitViewItems.contains(threads) { removeSplitViewItem(threads) }
        let isSideBySide = new == .left || new == .right
        let isFirst = new == .left || new == .top
        splitView.isVertical = isSideBySide
        threads.minimumThickness = isSideBySide ? 260 : 180
        // 上下では、ツールバーの下の分と書き込み欄を足しても読める高さ
        posts.minimumThickness = isSideBySide ? 380 : 340
        insertSplitViewItem(threads, at: isFirst ? 0 : 1)
        view.layoutSubtreeIfNeeded()
        let saved = defaults?.double(forKey: isSideBySide ? Self.widthKey : Self.heightKey) ?? 0
        let size = saved > 0 ? saved : isSideBySide ? 309 : 260
        let total = isSideBySide ? splitView.bounds.width : splitView.bounds.height
        splitView.setPosition(isFirst ? size : total - splitView.dividerThickness - size, ofDividerAt: 0)
        view.layoutSubtreeIfNeeded()
        if hadFocus { view.window?.makeFirstResponder(responder) }
        position = new
    }

    @objc private func resized() {
        guard let position else { return }
        let size = threads.viewController.view.frame.size
        if position == .left || position == .right {
            defaults?.set(size.width, forKey: Self.widthKey)
        } else {
            defaults?.set(size.height, forKey: Self.heightKey)
        }
    }
}
