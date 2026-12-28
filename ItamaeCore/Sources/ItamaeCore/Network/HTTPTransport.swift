import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var request = request
        request.timeoutInterval = 20
        // data(for:delegate:) は Linux で delegate が呼ばれず転送に従ってしまうので、task に直接渡す
        let (results, continuation) = AsyncStream<Result<(Data, URLResponse), any Error>>.makeStream()
        let task = session.dataTask(with: request) { data, response, error in
            if let data, let response, error == nil { continuation.yield(.success((data, response))) }
            else { continuation.yield(.failure(error ?? URLError(.badServerResponse))) }
            continuation.finish()
        }
        task.delegate = RedirectPolicy()
        task.resume()
        // 呼び出し側がキャンセルされると、何も受け取らずに終わる
        var iterator = results.makeAsyncIterator()
        guard let result = await iterator.next() else {
            task.cancel()
            throw URLError(.cancelled)
        }
        let (data, response) = try result.get()
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }

    // POST の本文を 5ch の外へ送り直さないため、従わない転送は 3xx の応答のまま返す
    static func follows(_ original: URLRequest, to redirected: URLRequest) -> Bool {
        original.httpMethod == "GET" && redirected.url?.scheme == "https" && isFiveChHost(redirected.url?.host() ?? "")
    }
}

private final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let follows = task.originalRequest.map { URLSessionTransport.follows($0, to: request) } ?? false
        completionHandler(follows ? request : nil)
    }
}
