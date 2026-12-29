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
        threads.minimumThickness = isSideBySide ? 260 : 140
        // 上下では、タブと題名と書き込み欄を引いても読める高さ
        posts.minimumThickness = isSideBySide ? 380 : 300
        insertSplitViewItem(threads, at: isFirst ? 0 : 1)
        if let window = view.window {
            // 低くした窓から上下に切り替えると分割の制約が破れてつぶれるので、高さは窓にも持たせる
            // 上の列の最小の高さには、ツールバーの下の分が足される
            let height = isSideBySide ? 0 : threads.minimumThickness + posts.minimumThickness + splitView.dividerThickness
                + view.safeAreaInsets.top
            window.contentMinSize.height = height
            if let content = window.contentView?.frame.size, content.height < height {
                let top = window.frame.maxY
                window.setContentSize(NSSize(width: content.width, height: height))
                if let visible = window.screen?.visibleFrame {
                    // 上の端を保って下へ広げ、画面に収まらない分は上へずらす
                    var frame = window.frame
                    frame.size.height = min(frame.height, visible.height)
                    frame.origin.y = max(visible.minY, min(top, visible.maxY) - frame.height)
                    window.setFrame(frame, display: false)
                }
            }
        }
        view.window?.layoutIfNeeded()
        let saved = defaults?.double(forKey: isSideBySide ? Self.widthKey : Self.heightKey) ?? 0
        let total = isSideBySide ? splitView.bounds.width : splitView.bounds.height
        // setPosition は最小の大きさを守らないので、レスの分を残す
        let room = total - splitView.dividerThickness - posts.minimumThickness
        let size = max(threads.minimumThickness, min(saved > 0 ? saved : isSideBySide ? 309 : 260, room))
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
