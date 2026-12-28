import AppKit

final class MainWindowController: NSWindowController {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        let split = NSSplitViewController()
        let sidebar = NSSplitViewItem(sidebarWithViewController: Self.emptyColumn())
        sidebar.minimumThickness = 170
        let threads = NSSplitViewItem(contentListWithViewController: Self.emptyColumn())
        threads.minimumThickness = 260
        let posts = NSSplitViewItem(viewController: Self.emptyColumn())
        posts.minimumThickness = 380
        split.splitViewItems = [sidebar, threads, posts]
        split.splitView.autosaveName = "MainSplit"

        let window = NSWindow(contentViewController: split)
        window.title = "いたまえ"
        // contentViewController を入れるとウインドウが縮むので、大きさはその後で指定する
        window.setContentSize(NSSize(width: 1140, height: 720))
        window.center()
        window.setFrameAutosaveName("Main")
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    private static func emptyColumn() -> NSViewController {
        let controller = NSViewController()
        controller.view = NSView()
        return controller
    }
}
