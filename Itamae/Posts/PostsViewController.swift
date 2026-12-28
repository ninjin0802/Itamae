import AppKit
import Observation

/// レスの列。本文はまだなく、知らせとスレの題名だけを出す
final class PostsViewController: NSViewController {
    private struct State: Sendable {
        let notice: String?
        let canRetry: Bool
        let title: String
    }

    private let model: AppModel
    let noticeBar = NSStackView()
    let notice = NSTextField(labelWithString: "")
    let retryButton = NSButton()
    private let separator = NSBox()
    private let threadTitle = NSTextField(wrappingLabelWithString: "")

    init(model: AppModel) {
        self.model = model
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    override func loadView() {
        notice.font = .systemFont(ofSize: 12)
        notice.lineBreakMode = .byTruncatingTail
        notice.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        notice.setContentHuggingPriority(.defaultLow, for: .horizontal)
        retryButton.title = "再読み込み"
        retryButton.bezelStyle = .push
        retryButton.controlSize = .small
        retryButton.target = self
        retryButton.action = #selector(retry)
        let close = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "閉じる")!,
                             target: self, action: #selector(closeNotice))
        close.isBordered = false
        noticeBar.setViews([notice, retryButton, close], in: .leading)
        noticeBar.edgeInsets = NSEdgeInsets(top: 4, left: 28, bottom: 4, right: 12)
        separator.boxType = .separator
        threadTitle.font = .systemFont(ofSize: 14, weight: .semibold)

        let header = NSStackView(views: [noticeBar, separator])
        header.orientation = .vertical
        header.spacing = 0
        view = NSView()
        for child in [header, threadTitle] {
            child.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            noticeBar.widthAnchor.constraint(equalTo: header.widthAnchor),
            threadTitle.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 13),
            threadTitle.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            threadTitle.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),
        ])
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { [weak self, model] in
            for await state in Observations({
                State(notice: model.notice, canRetry: model.canRetry, title: model.thread?.title ?? "")
            }) {
                guard let self else { return }
                notice.stringValue = state.notice ?? ""
                notice.toolTip = state.notice
                noticeBar.isHidden = state.notice == nil
                separator.isHidden = state.notice == nil
                retryButton.isHidden = !state.canRetry
                threadTitle.stringValue = state.title
            }
        }
    }

    @objc private func retry() {
        Task { await model.retry() }
    }

    @objc private func closeNotice() {
        model.dismissNotice()
    }
}
