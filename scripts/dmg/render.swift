// background.svg を 1x と 2x の入った background.tiff にする。ウインドウは出さない
import WebKit

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let folder = URL(fileURLWithPath: CommandLine.arguments[1])

final class Renderer: NSObject, WKNavigationDelegate {
    func webView(_ view: WKWebView, didFinish navigation: WKNavigation!) {
        // 文字が描かれるまで待つ
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            view.takeSnapshot(with: nil) { image, error in
                guard let image else { fatalError("\(String(describing: error))") }
                let reps = [1, 2].map { scale in
                    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 660 * scale, pixelsHigh: 400 * scale,
                                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
                        .retagging(with: .sRGB)!
                    // 大きさ（pt）を同じにすると、2 倍の方が Retina 用になる
                    rep.size = NSSize(width: 660, height: 400)
                    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
                    NSGraphicsContext.current?.imageInterpolation = .high
                    image.draw(in: NSRect(origin: .zero, size: rep.size))
                    NSGraphicsContext.current?.flushGraphics()
                    return rep
                }
                let tiff = NSBitmapImageRep.representationOfImageReps(in: reps, using: .tiff,
                                                                      properties: [.compressionMethod: NSBitmapImageRep.TIFFCompression.lzw.rawValue])!
                try! tiff.write(to: folder.appendingPathComponent("background.tiff"))
                exit(0)
            }
        }
    }
}

let renderer = Renderer()
let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1320, height: 800))
view.navigationDelegate = renderer
view.loadFileURL(folder.appendingPathComponent("background.svg"), allowingReadAccessTo: folder)
app.run()
