import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CachedDat: Hashable, Sendable {
    public let data: Data
    public let lastModified: String?

    public init(data: Data, lastModified: String?) {
        self.data = data
        self.lastModified = lastModified
    }
}

public enum DatResult: Hashable, Sendable {
    case unchanged
    case updated(CachedDat)
    case gone
}

public enum FetchError: Error, Hashable {
    case http(Int)
    case tooLarge
    case invalidAddress
    case invalidContent
}

enum UserAgent {
    static func string(version: String) -> String { "Monazilla/1.00 (Itamae/\(version))" }
}

public struct FiveChClient: Sendable {
    static let limit = 16 * 1024 * 1024

    private let transport: any HTTPTransport
    private let version: String

    public init(transport: any HTTPTransport, version: String) {
        self.transport = transport
        self.version = version
    }

    public func boardMenu() async throws -> Data {
        try await whole(request(host: "menu.5ch.io", path: "bbsmenu.json"))
    }

    public func subjects(of board: Board) async throws -> Data {
        guard isBoardDirectory(board.directory) else { throw FetchError.invalidAddress }
        return try await whole(request(host: board.host, path: "\(board.directory)/subject.txt"))
    }

    public func dat(host: String, id: ThreadID, cached: CachedDat?) async throws -> DatResult {
        let plain = try request(host: host, path: "\(id.board)/dat/\(id.key).dat")
        guard let cached, !cached.data.isEmpty else { return try await full(plain) }

        let start = cached.data.count - 1
        var partial = plain
        partial.setValue("bytes=\(start)-", forHTTPHeaderField: "Range")
        partial.setValue(cached.lastModified, forHTTPHeaderField: "If-Modified-Since")
        // 圧縮されると Range の位置が保存済みのバイト列とずれる
        partial.setValue("identity", forHTTPHeaderField: "Accept-Encoding")

        let (body, response) = try await send(partial)
        guard !redirected(response, from: partial) else { return .gone }
        switch response.statusCode {
        case 206:
            // 保存済みの末尾と重ねた1バイトが改行でなければ、途中のレスが削除されて位置がずれている
            guard cached.data.last == 0x0A, body.first == 0x0A,
                  response.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(start)-") == true
            else { return try await full(plain) }
            if body.count == 1 { return .unchanged }
            let data = cached.data + body.dropFirst()
            guard data.count <= Self.limit else { throw FetchError.tooLarge }
            return .updated(CachedDat(data: data, lastModified: response.value(forHTTPHeaderField: "Last-Modified")))
        case 416:
            return try await full(plain)
        default:
            return try result(body, response)
        }
    }

    private func full(_ request: URLRequest) async throws -> DatResult {
        let (body, response) = try await send(request)
        guard !redirected(response, from: request) else { return .gone }
        return try result(body, response)
    }

    private func result(_ body: Data, _ response: HTTPURLResponse) throws -> DatResult {
        switch response.statusCode {
        case 200:
            // 障害時の空やエラーページで、取り直せない保存済みログを上書きしない
            guard body.prefix(while: { $0 != 0x0A }).range(of: Data("<>".utf8)) != nil
            else { throw FetchError.invalidContent }
            return .updated(CachedDat(data: body, lastModified: response.value(forHTTPHeaderField: "Last-Modified")))
        case 304: return .unchanged
        case 300..<400, 404, 410: return .gone
        default: throw FetchError.http(response.statusCode)
        }
    }

    private func whole(_ request: URLRequest) async throws -> Data {
        let (body, response) = try await send(request)
        guard !redirected(response, from: request), response.statusCode == 200 else {
            throw FetchError.http(response.statusCode)
        }
        return body
    }

    // 板のサーバーの引っ越しは、対象のドメインの中の同じパスになる
    private func redirected(_ response: HTTPURLResponse, from request: URLRequest) -> Bool {
        guard let url = response.url, let host = url.host() else { return true }
        return !isAllowedHost(host) || url.path != request.url?.path
    }

    // host は板一覧や保存データから来るので、5ch と BBSPINK 以外へは送らない
    private func request(host: String, path: String) throws -> URLRequest {
        guard isAllowedHost(host), let url = URL(string: "https://\(host)/\(path)")
        else { throw FetchError.invalidAddress }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(UserAgent.string(version: version), forHTTPHeaderField: "User-Agent")
        return request
    }

    // shortcut: 受け取り終えてから大きさを調べる。メモリが問題になったら受信中に打ち切る
    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (body, response) = try await transport.send(request)
        guard body.count <= Self.limit else { throw FetchError.tooLarge }
        return (body, response)
    }
}
