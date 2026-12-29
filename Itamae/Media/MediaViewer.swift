import AppKit

/// ウインドウの中に重ねて、画像を大きく見る。`Esc` か画像の外を押すと閉じる
final class MediaViewer: NSView {
    let picture = NSImageView()
    private(set) var loading: Task<Void, Never>?
    var close: () -> Void = {}

    init(frame: NSRect, url: URL, loader: MediaLoader, scale: CGFloat) {
        super.init(frame: frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0, alpha: 0.85).cgColor
        picture.imageScaling = .scaleProportionallyDown
        picture.animates = true
        picture.frame = bounds.insetBy(dx: 24, dy: 24)
        picture.autoresizingMask = [.width, .height]
        addSubview(picture)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityModal(true)
        setAccessibilityLabel("画像")
        let box = CGSize(width: picture.frame.width * scale, height: picture.frame.height * scale)
        loading = Task { [weak self] in
            guard let data = await loader.data(url), let (source, size) = MediaLoader.open(data), !Task.isCancelled
            else { return }
            // 動く GIF は、元のデータのまま渡すと動く。全部のコマを開いた大きさ（画素 × 4 バイト）が大きければ静止画にする
            let frames = CGImageSourceGetCount(source)
            if frames > 1, Double(frames) * size.width * size.height * 4 <= 100 * 1024 * 1024 {
                let image = NSImage(data: data)
                image?.size = NSSize(width: size.width / scale, height: size.height / scale)
                self?.picture.image = image
            } else if let image = await MediaLoader.decode(data, fitting: box) {
                self?.picture.image = NSImage(cgImage: image, size: NSSize(width: CGFloat(image.width) / scale,
                                                                             height: CGFloat(image.height) / scale))
            }
        }
    }

    required init?(coder: NSCoder) { fatalError("xib は使わない") }

    /// 画像が実際に描かれている所
    var pictureRect: NSRect {
        guard let size = picture.image?.size, size.width > 0, size.height > 0 else { return .zero }
        let fit = min(1, picture.frame.width / size.width, picture.frame.height / size.height)
        let drawn = NSSize(width: size.width * fit, height: size.height * fit)
        return NSRect(x: picture.frame.midX - drawn.width / 2, y: picture.frame.midY - drawn.height / 2,
                      width: drawn.width, height: drawn.height)
    }

    override var acceptsFirstResponder: Bool { true }

    // 下の画面に、クリックとキーを通さない
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func mouseDown(with event: NSEvent) {
        if !pictureRect.contains(convert(event.locationInWindow, from: nil)) { close() }
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { close() }
    }

    override func scrollWheel(with event: NSEvent) {}

    override func accessibilityPerformCancel() -> Bool {
        close()
        return true
    }
}
