import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import ItamaeCore

private struct Reply: Sendable {
    var status = 200
    var body = ""
    var headers: [String: String] = [:]
    var url: String? // 転送先
}

private actor FakeTransport: HTTPTransport {
    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        let reply = replies.removeFirst()
        let url = reply.url.map { URL(string: $0)! } ?? request.url!
        let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        return (Data(reply.body.utf8), response)
    }
}

private let id = ThreadID(board: "soft", key: "1768580567")!
private let cached = CachedDat(data: Data("abc\n".utf8), lastModified: "昔")
private let board = Board(name: "板", host: "egg.5ch.io", directory: "soft")

private func fetch(_ replies: [Reply], cached: CachedDat? = cached) async throws -> (DatResult, [URLRequest]) {
    let transport = FakeTransport(replies)
    let result = try await FiveChClient(transport: transport, version: "0.1.0").dat(host: "egg.5ch.io", id: id, cached: cached)
    return (result, await transport.requests)
}

private func partial(_ body: String, range: String? = "bytes 3-9/10", modified: String? = "今") -> Reply {
    var headers: [String: String] = [:]
    headers["Content-Range"] = range
    headers["Last-Modified"] = modified
    return Reply(status: 206, body: body, headers: headers)
}

private func expectPlain(_ request: URLRequest) {
    #expect(request.value(forHTTPHeaderField: "Range") == nil)
    #expect(request.value(forHTTPHeaderField: "If-Modified-Since") == nil)
}

@Test func すべての要求に名乗りとhttpsを使う() async throws {
    let transport = FakeTransport([Reply(body: "menu"), Reply(body: "subject"), Reply(body: "a<>b")])
    let client = FiveChClient(transport: transport, version: "0.1.0")
    #expect(try await client.boardMenu() == Data("menu".utf8))
    #expect(try await client.subjects(of: board) == Data("subject".utf8))
    _ = try await client.dat(host: "egg.5ch.io", id: id, cached: nil)
    let requests = await transport.requests
    #expect(requests.map { $0.url!.absoluteString } == [
        "https://menu.5ch.io/bbsmenu.json",
        "https://egg.5ch.io/soft/subject.txt",
        "https://egg.5ch.io/soft/dat/1768580567.dat",
    ])
    for request in requests {
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Monazilla/1.00 (Itamae/0.1.0)")
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }
}

@Test(arguments: [nil, CachedDat(data: Data(), lastModified: "昔")]) func 保存がなければ全体を取る(cached: CachedDat?) async throws {
    let (result, requests) = try await fetch([Reply(body: "new<>\n", headers: ["Last-Modified": "今"])], cached: cached)
    #expect(result == .updated(CachedDat(data: Data("new<>\n".utf8), lastModified: "今")))
    #expect(requests.count == 1)
    expectPlain(requests[0])
}

@Test func 続きを要求してつなげる() async throws {
    let (result, requests) = try await fetch([partial("\ndef\n")])
    #expect(result == .updated(CachedDat(data: Data("abc\ndef\n".utf8), lastModified: "今")))
    #expect(requests[0].value(forHTTPHeaderField: "Range") == "bytes=3-")
    #expect(requests[0].value(forHTTPHeaderField: "If-Modified-Since") == "昔")
    #expect(requests[0].value(forHTTPHeaderField: "Accept-Encoding") == "identity")
}

@Test func 続きの応答に日時がなければnil() async throws {
    let (result, _) = try await fetch([partial("\ndef\n", modified: nil)])
    #expect(result == .updated(CachedDat(data: Data("abc\ndef\n".utf8), lastModified: nil)))
}

@Test func 改行だけなら変化なし() async throws {
    #expect(try await fetch([partial("\n")]).0 == .unchanged)
}

@Test(arguments: [
    partial("x\n"), partial(""), partial("\ndef\n", range: "bytes 0-9/10"), partial("\ndef\n", range: nil), Reply(status: 416),
]) fileprivate func ずれたら全体を取り直す(first: Reply) async throws {
    let (result, requests) = try await fetch([first, Reply(body: "new<>\n")])
    #expect(result == .updated(CachedDat(data: Data("new<>\n".utf8), lastModified: nil)))
    #expect(requests.count == 2)
    expectPlain(requests[1])
}

@Test func 保存が改行で終わらなければ取り直す() async throws {
    let (result, requests) = try await fetch([partial("\ndef\n", range: "bytes 2-9/10"), Reply(body: "new<>\n")],
                                             cached: CachedDat(data: Data("abc".utf8), lastModified: nil))
    #expect(result == .updated(CachedDat(data: Data("new<>\n".utf8), lastModified: nil)))
    #expect(requests.count == 2)
}

@Test func 取り直しは1回だけで同じ判定を使う() async throws {
    #expect(try await fetch([Reply(status: 416), Reply(status: 404)]).0 == .gone)
    await #expect(throws: FetchError.http(503)) { try await fetch([Reply(status: 416), Reply(status: 503)]) }
    await #expect(throws: FetchError.http(416)) { try await fetch([Reply(status: 416), Reply(status: 416)]) }
    await #expect(throws: FetchError.http(206)) { try await fetch([Reply(status: 416), partial("\ndef\n")]) }
}

@Test func 状態番号ごとの扱い() async throws {
    #expect(try await fetch([Reply(body: "new<>\n")]).0 == .updated(CachedDat(data: Data("new<>\n".utf8), lastModified: nil)))
    #expect(try await fetch([Reply(status: 304)]).0 == .unchanged)
    #expect(try await fetch([Reply(status: 404)]).0 == .gone)
    #expect(try await fetch([Reply(status: 410)]).0 == .gone)
    await #expect(throws: FetchError.http(503)) { try await fetch([Reply(status: 503)]) }
}

@Test func 大きすぎる応答は失敗する() async throws {
    let limit = 16 * 1024 * 1024
    let big = String(repeating: "a", count: limit + 1)
    await #expect(throws: FetchError.tooLarge) { try await fetch([Reply(body: big)]) }
    // つなげた後の大きさで判定する(保存済み 4 バイト)
    await #expect(throws: FetchError.tooLarge) {
        try await fetch([partial("\n" + String(repeating: "a", count: limit - 3))])
    }
    let client = FiveChClient(transport: FakeTransport([Reply(body: big)]), version: "0.1.0")
    await #expect(throws: FetchError.tooLarge) { try await client.boardMenu() }
}

@Test func 転送されたら読まない() async throws {
    let moved = Reply(body: "<html>", url: "https://egg.5ch.io/moved.html")
    #expect(try await fetch([moved]).0 == .gone)
    let client = FiveChClient(transport: FakeTransport([moved, moved]), version: "0.1.0")
    await #expect(throws: FetchError.http(200)) { try await client.boardMenu() }
    await #expect(throws: FetchError.http(200)) { try await client.subjects(of: board) }
}

@Test func 板の取得に失敗したら状態番号を返す() async throws {
    let client = FiveChClient(transport: FakeTransport([Reply(status: 503)]), version: "0.1.0")
    await #expect(throws: FetchError.http(503)) { try await client.subjects(of: board) }
}

@Test(arguments: ["example.com", "evil5ch.io", "5ch.io", "evilbbspink.com", "bbspink.com", "a.bbspink.com.example.com", "a.5ch.io.example.com", "example.com/.5ch.io", "u@a.5ch.io", "a.5ch.io:80", ""])
func 対象外のホストとは通信しない(host: String) async throws {
    let transport = FakeTransport([])
    let client = FiveChClient(transport: transport, version: "0.1.0")
    await #expect(throws: FetchError.invalidAddress) { try await client.dat(host: host, id: id, cached: nil) }
    await #expect(throws: FetchError.invalidAddress) { try await client.subjects(of: Board(name: "板", host: host, directory: "soft")) }
    #expect(await transport.requests.isEmpty)
}

@Test(arguments: ["..", "a/b", "a?b", ""]) func 不正な板とは通信しない(directory: String) async throws {
    let transport = FakeTransport([])
    let client = FiveChClient(transport: transport, version: "0.1.0")
    await #expect(throws: FetchError.invalidAddress) {
        try await client.subjects(of: Board(name: "板", host: "egg.5ch.io", directory: directory))
    }
    #expect(await transport.requests.isEmpty)
}

@Test func 別の5chホストの同じパスなら読む() async throws {
    let dat = Reply(body: "new<>\n", url: "https://fox.5ch.io/soft/dat/1768580567.dat")
    #expect(try await fetch([dat], cached: nil).0 == .updated(CachedDat(data: Data("new<>\n".utf8), lastModified: nil)))
    let list = Reply(body: "subject", url: "https://fox.5ch.io/soft/subject.txt")
    let client = FiveChClient(transport: FakeTransport([list]), version: "0.1.0")
    #expect(try await client.subjects(of: board) == Data("subject".utf8))
}

@Test(arguments: ["example.com", "evil5ch.io", "a.5ch.io.example.com"]) func 別ドメインの同じパスは読まない(host: String) async throws {
    let dat = Reply(body: "new<>\n", url: "https://\(host)/soft/dat/1768580567.dat")
    #expect(try await fetch([dat]).0 == .gone)
    #expect(try await fetch([dat], cached: nil).0 == .gone)
    let list = Reply(body: "subject", url: "https://\(host)/soft/subject.txt")
    let client = FiveChClient(transport: FakeTransport([list]), version: "0.1.0")
    await #expect(throws: FetchError.http(200)) { try await client.subjects(of: board) }
}

@Test(arguments: [301, 302, 307, 308]) func 従わなかった転送はスレがなくなった扱い(status: Int) async throws {
    #expect(try await fetch([Reply(status: status)]).0 == .gone)
    #expect(try await fetch([Reply(status: status)], cached: nil).0 == .gone)
    let client = FiveChClient(transport: FakeTransport([Reply(status: status)]), version: "0.1.0")
    await #expect(throws: FetchError.http(status)) { try await client.subjects(of: board) }
}

@Test(arguments: ["", "<!DOCTYPE html>\n<p>a<>b</p>\n", "Service Unavailable"]) func datの形でない200は失敗にする(body: String) async throws {
    await #expect(throws: FetchError.invalidContent) { try await fetch([Reply(body: body)], cached: nil) }
    // 続きの要求に 200 が返った場合と、取り直した場合も同じ
    await #expect(throws: FetchError.invalidContent) { try await fetch([Reply(body: body)]) }
    await #expect(throws: FetchError.invalidContent) { try await fetch([Reply(status: 416), Reply(body: body)]) }
}

@Test func BBSPINKの一覧とdatは同じ板のサーバーから取る() async throws {
    let transport = FakeTransport([Reply(body: "subject"), Reply(body: "a<>b\n")])
    let client = FiveChClient(transport: transport, version: "0.1.0")
    _ = try await client.subjects(of: Board(name: "板", host: "mercury.bbspink.com", directory: "soft"))
    _ = try await client.dat(host: "mercury.bbspink.com", id: id, cached: nil)
    #expect(await transport.requests.map { $0.url!.absoluteString } == [
        "https://mercury.bbspink.com/soft/subject.txt", "https://mercury.bbspink.com/soft/dat/1768580567.dat",
    ])
}
