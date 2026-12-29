import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import ItamaeCore

/// 作り物。実際の形（項目に link はなく、guid がアドレス）に合わせる
private func rss(_ items: [(title: String, url: String, board: String)]) -> Data {
    let body = items.map {
        "<item><title>\($0.title)</title><guid isPermaLink=\"true\">\($0.url)</guid>"
            + "<description>x</description><pubDate>Tue, 29 Dec 2026 16:13:12 +0900</pubDate>"
            + "<category>\($0.board)</category></item>"
    }.joined()
    return Data(("<?xml version=\"1.0\" encoding=\"UTF-8\" ?><rss version=\"2.0\"><channel><title>検索</title>"
        + "<link>http://ff5ch.syoboi.jp/?q=x</link><description />\(body)</channel></rss>").utf8)
}

private let one = rss([("作り物のスレ  (5)", "http://egg.5ch.io/test/read.cgi/mac/1700000001/", "新・mac")])

private actor FakeTransport: HTTPTransport {
    var body = one
    var status = 200
    private(set) var requests: [URLRequest] = []
    func set(_ body: Data, status: Int = 200) { (self.body, self.status) = (body, status) }
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        return (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

@Suite struct TitleSearchTests {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func 題名と板とレス数とアドレスを取り出す() throws {
        let found = try SearchFeed.parse(rss([
            ("A &amp; B (改)  (12)", "http://mi.5ch.io/test/read.cgi/news4vip/1700000002/", "ニュー速VIP"),
            ("ピンク  (1)", "https://mercury.bbspink.com/test/read.cgi/hsaloon/1700000003/", "板"),
            ("数なし", "http://egg.5ch.net/test/read.cgi/mac/1700000004/", "新・mac"),
        ]))
        #expect(found.map(\.title) == ["A & B (改)", "ピンク", "数なし"])
        #expect(found.map(\.board) == ["ニュー速VIP", "板", "新・mac"])
        #expect(found.map(\.count) == [12, 1, nil])
        #expect(found.map(\.link.host) == ["mi.5ch.io", "mercury.bbspink.com", "egg.5ch.io"])
        #expect(found[0].link.id == ThreadID(board: "news4vip", key: "1700000002"))
    }

    @Test func ほかの宛先とスレでないアドレスは捨てる() throws {
        let bad = ["http://example.com/test/read.cgi/mac/1700000001/", "http://5ch.io.example.com/test/read.cgi/mac/1700000001/",
                   "http://egg.5ch.io/mac/", "http://egg.5ch.io/test/read.cgi/mac/abc/", "ftp://egg.5ch.io/test/read.cgi/mac/1700000001/",
                   "file:///etc/passwd", ""]
        #expect(try SearchFeed.parse(rss(bad.map { ("題  (1)", $0, "板") })).isEmpty)
        #expect(try SearchFeed.parse(rss([])).isEmpty)
    }

    @Test(arguments: [
        "", "こんにちは", "<html><body>Error</body></html>", "<rss><channel><item><title>切れている",
        "<?xml version=\"1.0\"?><!DOCTYPE rss [<!ENTITY x SYSTEM \"file:///etc/passwd\">]><rss><channel><item><title>&x;</title></item></channel></rss>",
        "<?xml version=\"1.0\"?><!DOCTYPE rss [<!ENTITY a \"aaaaaaaaaa\"><!ENTITY b \"&a;&a;&a;&a;&a;&a;\">]><rss><channel>&b;</channel></rss>",
    ])
    func 壊れた内容と実体の宣言は受け付けない(text: String) {
        #expect(throws: SearchError.invalid) { try SearchFeed.parse(Data(text.utf8)) }
    }

    @Test func 大きすぎる応答は読まない() async throws {
        let transport = FakeTransport()
        await transport.set(one + Data(repeating: 0x20, count: TitleSearch.limit))
        let search = TitleSearch(transport: transport, version: "0.1.0")
        await #expect(throws: SearchError.tooLarge) { try await search.search("mac", now: start) }
        await transport.set(one, status: 503)
        await #expect(throws: SearchError.http(503)) { try await search.search("mac", now: start + 10) }
    }

    @Test func 時計が戻っても10秒より長く待たせない() async throws {
        let transport = FakeTransport()
        await transport.set(one)
        let search = TitleSearch(transport: transport, version: "0.1.0")
        _ = try await search.search("mac", now: start)
        await #expect(throws: SearchError.wait(10)) { try await search.search("win", now: start - 3600) }
        _ = try await search.search("win", now: start - 3590)
        #expect(await transport.requests.count == 2)
    }

    @Test func 言葉をそのまま送りアプリ名だけを名乗る() async throws {
        let transport = FakeTransport()
        _ = try await TitleSearch(transport: transport, version: "0.1.0").search("C++ & 自作", now: start)
        let request = try #require(await transport.requests.first)
        #expect(request.url?.absoluteString
            == "https://ff5ch.syoboi.jp/?q=C%2B%2B%20%26%20%E8%87%AA%E4%BD%9C&alt=rss")
        #expect(request.value(forHTTPHeaderField: "User-Agent") == "Itamae/0.1.0")
        #expect(request.httpMethod == "GET")
    }

    @Test func 十秒あけ同じ言葉は60秒の間使い回す() async throws {
        let transport = FakeTransport()
        let search = TitleSearch(transport: transport, version: "0.1.0")
        #expect(try await search.search("mac", now: start).count == 1)
        #expect(try await search.search("mac", now: start + 59).count == 1)
        #expect(await transport.requests.count == 1)
        #expect(try await search.search("mac", now: start + 60).count == 1)
        #expect(await transport.requests.count == 2)
        await #expect(throws: SearchError.wait(7)) { try await search.search("win", now: start + 63.5) }
        #expect(await transport.requests.count == 2)
        _ = try await search.search("win", now: start + 70)
        #expect(await transport.requests.count == 3)
        // 失敗も1回に数え、失敗した言葉は使い回さない
        await transport.set(Data("x".utf8))
        await #expect(throws: SearchError.invalid) { try await search.search("linux", now: start + 80) }
        await #expect(throws: SearchError.wait(10)) { try await search.search("linux", now: start + 80) }
        #expect(await transport.requests.count == 4)
    }
}
