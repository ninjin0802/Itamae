import Foundation
import ImageIO
import ItamaeCore
import UniformTypeIdentifiers

/// 画像などを読む。5ch とは別の通信で、Cookie も Referer も送らない
@MainActor final class MediaLoader {
    nonisolated static let limit = 20 * 1024 * 1024
    nonisolated static let slots = 4

    private let session: URLSession
    private var running = 0
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(configuration: URLSessionConfiguration = MediaLoader.configuration()) {
        session = URLSession(configuration: configuration)
    }

    nonisolated static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = URLCache(memoryCapacity: 0, diskCapacity: 100 * 1024 * 1024,
                                          directory: URL.cachesDirectory.appending(path: "media"))
        configuration.timeoutIntervalForRequest = 20
        return configuration
    }

    /// 中身。読めなければ nil
    func data(_ url: URL) async -> Data? {
        await run(url, headersOnly: false)?.data
    }

    /// 転送を確かめながらたどった先。中身は受け取らない
    func resolve(_ url: URL) async -> URL? {
        await run(url, headersOnly: true)?.url
    }

    private func run(_ url: URL, headersOnly: Bool) async -> (data: Data, url: URL)? {
        if running < Self.slots { running += 1 } else { await withCheckedContinuation { waiting.append($0) } }
        defer { if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().resume() } }
        guard !Task.isCancelled, MediaLink.allows(url) else { return nil }
        let task = session.dataTask(with: url)
        let download = Download(headersOnly: headersOnly)
        task.delegate = download
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                download.finish = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    // 呼び出しはセッションの直列の待ち行列だけから来る
    private final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        let headersOnly: Bool
        var finish: CheckedContinuation<(data: Data, url: URL)?, Never>?
        private var data = Data()
        private var url: URL?

        init(headersOnly: Bool) { self.headersOnly = headersOnly }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            completionHandler(request.url.map(MediaLink.allows) == true ? request : nil)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  headersOnly || response.expectedContentLength <= MediaLoader.limit
            else { return completionHandler(.cancel) }
            url = response.url
            completionHandler(headersOnly ? .cancel : .allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
            data.append(chunk)
            // 長さを名乗らない応答もあるので、受け取りながら数える
            if data.count > MediaLoader.limit {
                data = Data()
                url = nil
                dataTask.cancel()
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let succeeded = headersOnly || error == nil
            finish?.resume(returning: succeeded ? url.map { (data, $0) } : nil)
            finish = nil
        }
    }

    /// `box`（画素）に収まる大きさに縮めて復号する。画像でなければ nil
    @concurrent nonisolated static func decode(_ data: Data, fitting box: CGSize) async -> CGImage? {
        guard let (source, size) = open(data) else { return nil }
        let scale = min(1, box.width / size.width, box.height / size.height)
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, (max(size.width, size.height) * scale).rounded()),
        ] as CFDictionary)
    }

    /// 読める形式の画像と、向きを直した後の画素の大きさ
    nonisolated static func open(_ data: Data) -> (CGImageSource, CGSize)? {
        let types: [UTType] = [.jpeg, .png, .gif, .webP, .heic, .heif]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }), types.contains(type),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              // 小さいファイルでも画素が多いと、復号でメモリを使い切る
              width > 0, height > 0, width <= 100_000_000 / height
        else { return nil }
        let isTurned = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return (source, isTurned ? CGSize(width: height, height: width) : CGSize(width: width, height: height))
    }
}
