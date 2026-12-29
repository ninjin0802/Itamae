import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import ItamaeCore

private enum Reply: Sendable {
    case page(String, status: Int = 200, url: String? = nil, headers: [String: String] = [:])
    case failure(URLError.Code)
}

private actor FakeTransport: HTTPTransport {
    private var replies: [Reply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: [Reply]) { self.replies = replies }

    var posts: [URLRequest] { requests.filter { $0.httpMethod == "POST" } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        switch replies.removeFirst() {
        case let .failure(code): throw URLError(code)
        case let .page(html, status, url, headers):
            let url = url.map { URL(string: $0)! } ?? request.url!
            return (CP932.encode(html), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)!)
        }
    }
}

private let id = ThreadID(board: "soft", key: "1768580567")!
private let draft = Draft(name: "名\r\n前", mail: "sa\nge", message: "1\n2\r3\r\n😀")
private let success = Reply.page("<title>書きこみました。</title>")

private func threadPage(bbs: String = "soft", key: String = "1768580567") -> Reply {
    .page("""
    <form method="POST" action="//egg.5ch.io/test/bbs.cgi"><input name="FROM"><input name="mail"><textarea name="MESSAGE"></textarea>
    <input type="hidden" name="bbs" value="\(bbs)"><input type="hidden" name="key" value="\(key)">
    <input type="hidden" name="time" value="1798490309"><input type="submit" name="submit" value="書き込む"></form>
    """)
}

private func poster(_ transport: FakeTransport) -> Poster {
    Poster(transport: transport, version: "0.1.0")
}

private func body(_ request: URLRequest) -> String {
    String(decoding: request.httpBody ?? Data(), as: UTF8.self)
}

private func expectHeaders(_ request: URLRequest) {
    #expect(request.value(forHTTPHeaderField: "User-Agent") == "Monazilla/1.00 (Itamae/0.1.0)")
    #expect(request.value(forHTTPHeaderField: "Referer") == "https://egg.5ch.io/test/read.cgi/soft/1768580567/")
    #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
}

@Test func フォームを取ってから1回だけ送る() async throws {
    let transport = FakeTransport([threadPage(), success])
    #expect(try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) == .success(number: nil))
    let requests = await transport.requests
    #expect(requests.map { $0.url!.absoluteString } == [
        "https://egg.5ch.io/test/read.cgi/soft/1768580567/l1", "https://egg.5ch.io/test/bbs.cgi",
    ])
    requests.forEach(expectHeaders)
    #expect(await transport.posts.count == 1)
    #expect(requests[1].value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
    #expect(body(requests[1]) == "bbs=soft&key=1768580567&time=1798490309"
        + "&FROM=%96%BC%91O&mail=sage&MESSAGE=1%0D%0A2%0D%0A3%0D%0A%26%23128512%3B&submit=%8F%91%82%AB%8D%9E%82%DE")
}

@Test(arguments: [
    Reply.failure(.timedOut), .failure(.networkConnectionLost), .failure(.cancelled),
    .page("", status: 502), .page("<title>書きこみました。</title>", url: "https://example.com/test/bbs.cgi"),
]) fileprivate func 送った後の異常は不明で送り直さない(reply: Reply) async throws {
    let transport = FakeTransport([threadPage(), reply])
    #expect(try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) == .unknown)
    #expect(await transport.posts.count == 1)
}

@Test(arguments: [
    Reply.failure(.timedOut), .page("", status: 503), .page("フォームなし"),
    .page("<form action=/test/bbs.cgi></form>", url: "https://example.com/test/read.cgi/soft/1768580567/l1"),
    .page("<form action=/test/bbs.cgi></form>", url: "https://egg.5ch.io/moved"),
    threadPage(bbs: "other"), threadPage(key: "1768580568"), .page("<form action=/test/bbs.cgi></form>"),
]) fileprivate func 送る前の失敗はthrowする(reply: Reply) async {
    let transport = FakeTransport([reply])
    await #expect(throws: (any Error).self) { try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) }
    #expect(await transport.posts.isEmpty)
}

@Test func 対象外のホストとは通信しない() async {
    let transport = FakeTransport([])
    await #expect(throws: FetchError.invalidAddress) { try await poster(transport).submit(draft, host: "example.com", id: id) }
    #expect(await transport.requests.isEmpty)
}

@Test func 確認画面は自動で送り直さず同意された1回だけ送る() async throws {
    let confirmPage = Reply.page("""
    <title>書き込み確認</title><body><form method="POST" action="../test/bbs.cgi?guid=ON">
    <input type="hidden" name="MESSAGE" value="1
    &#128512;"><input type="hidden" name="bbs" value="soft"><input type="hidden" name="key" value="1768580567">
    <input type="submit" name="submit" value="書き込む"></form></body>
    """)
    let transport = FakeTransport([threadPage(), confirmPage, success])
    let outcome = try await poster(transport).submit(draft, host: "egg.5ch.io", id: id)
    guard case let .confirm(_, form) = outcome else {
        Issue.record("確認画面にならない: \(outcome)")
        return
    }
    #expect(await transport.posts.count == 1)
    #expect(await poster(transport).confirm(form, id: id) == .success(number: nil))
    let posts = await transport.posts
    #expect(posts.count == 2)
    expectHeaders(posts[1])
    #expect(posts[1].url?.absoluteString == "https://egg.5ch.io/test/bbs.cgi?guid=ON")
    #expect(body(posts[1]).hasPrefix("MESSAGE=1%0D%0A%26%23128512%3B&bbs=soft&"))
}

@Test(arguments: [
    PostForm(action: URL(string: "https://example.com/test/bbs.cgi")!,
             fields: [.init(name: "bbs", value: "soft"), .init(name: "key", value: "1768580567")]),
    PostForm(action: URL(string: "https://egg.5ch.io/test/bbs.cgi")!, fields: []),
]) func 宛先やスレが不正なフォームは送らない(form: PostForm) async {
    let transport = FakeTransport([])
    #expect(await poster(transport).confirm(form, id: id) == .failure(message: "書き込めませんでした"))
    #expect(await transport.requests.isEmpty)
}

@Test(arguments: [302, 307]) func POSTの転送は不明で送り直さない(status: Int) async throws {
    let transport = FakeTransport([threadPage(), .page("<title>書きこみました。</title>", status: status)])
    #expect(try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) == .unknown)
    #expect(await transport.posts.count == 1)
}

@Test func フォーム取得の転送はthrowする() async {
    let transport = FakeTransport([.page("", status: 302)])
    await #expect(throws: FetchError.http(302)) { try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) }
}

@Test func BBSPINKへの投稿は同じサーバーへ送る() async throws {
    let page = Reply.page("""
    <form method="POST" action="//mercury.bbspink.com/test/bbs.cgi"><input type="hidden" name="bbs" value="soft">
    <input type="hidden" name="key" value="1768580567"><input type="submit" name="submit" value="書き込む"></form>
    """)
    let transport = FakeTransport([page, success])
    #expect(try await poster(transport).submit(draft, host: "mercury.bbspink.com", id: id) == .success(number: nil))
    #expect(await transport.requests.map { $0.url!.absoluteString } == [
        "https://mercury.bbspink.com/test/read.cgi/soft/1768580567/l1", "https://mercury.bbspink.com/test/bbs.cgi",
    ])
}

@Test func 成功の応答のX_Resnumを番号にする() async throws {
    let reply = Reply.page("<title>書きこみました。</title>", headers: ["x-resnum": "42"])
    let transport = FakeTransport([threadPage(), reply])
    #expect(try await poster(transport).submit(draft, host: "egg.5ch.io", id: id) == .success(number: 42))
}

// MARK: - スレ立て

private let board = Board(name: "板", host: "egg.5ch.io", directory: "soft")
private let pink = Board(name: "桃", host: "mercury.bbspink.com", directory: "pinkcafe")
private let newThread = ThreadDraft(subject: "題\r\n名😀", name: "名\n前", mail: "sa\rge", message: "1\n2")

private func createForm(_ bbs: String = "soft") -> String {
    """
    <form method="POST" accept-charset="Shift_JIS" action="/test/bbs.cgi"><input class="formelem" name="subject" required="">
    <input name="FROM"><input name="mail"><textarea name="MESSAGE"></textarea><input type="checkbox" name="autonext" value="1">
    <input type="hidden" name="site" value="top_software"><input type="hidden" name="bbs" value="\(bbs)">
    <input type="hidden" name="time" value="1798490309"><input type="hidden" name="cert" value="c">
    <input type="submit" name="submit" value="新規スレッド作成"></form>
    """
}

// 既存のスレへの返信のフォーム。題名の欄があっても key があれば使わない
private let replyForm = """
<form method=POST action="../test/bbs.cgi?guid=ON"><input name=subject><input type=hidden name=bbs value=pinkcafe>
<input type=hidden name=key value=1700000001><input type=submit name=submit value=書き込む></form>
"""
private let screenForm = """
<form method=POST action="/test/bbs.cgi?guid=ON"><input type=hidden name=bbs value=pinkcafe>
<input type=hidden name=time value=1><input type=submit name=submit value=新規スレッド作成画面へ></form>
"""

private func subjectValue(_ request: URLRequest) -> Bool { body(request).contains("subject=") }

@Test func 板のページのフォームから1回だけ立てる() async throws {
    let done = Reply.page("<title>書きこみました。</title>", headers: ["X-PostPlace": "soft/1800000000"])
    let transport = FakeTransport([.page(createForm()), done])
    let outcome = try await poster(transport).create(newThread, board: board)
    #expect(outcome == .success(number: nil, place: ThreadID(board: "soft", key: "1800000000")))
    let requests = await transport.requests
    #expect(requests.map { $0.url!.absoluteString } == ["https://egg.5ch.io/soft/", "https://egg.5ch.io/test/bbs.cgi"])
    #expect(requests[1].value(forHTTPHeaderField: "Referer") == "https://egg.5ch.io/soft/")
    #expect(body(requests[1]) == "site=top_software&bbs=soft&time=1798490309&cert=c"
        + "&subject=%91%E8%96%BC%26%23128512%3B&FROM=%96%BC%91O&mail=sage&MESSAGE=1%0D%0A2"
        + "&submit=%90V%8BK%83X%83%8C%83b%83h%8D%EC%90%AC")
}

@Test func BBSPINKは作成画面を経て立て返信のフォームは使わない() async throws {
    let transport = FakeTransport([.page(replyForm + replyForm + screenForm), .page(createForm("pinkcafe")), success])
    #expect(try await poster(transport).create(newThread, board: pink) == .success(number: nil))
    let posts = await transport.posts
    #expect(posts.count == 2)
    #expect(posts.allSatisfy { $0.url!.absoluteString.hasPrefix("https://mercury.bbspink.com/test/bbs.cgi") })
    #expect(!subjectValue(posts[0]) && !body(posts[0]).contains("key="))
    #expect(subjectValue(posts[1]) && !body(posts[1]).contains("key="))
}

@Test(arguments: [
    replyForm, createForm("other"), createForm().replacingOccurrences(of: #"name="subject""#, with: #"name="title""#),
    replyForm.replacingOccurrences(of: "pinkcafe", with: "soft"),
    screenForm.replacingOccurrences(of: "pinkcafe", with: "other"),
    screenForm.replacingOccurrences(of: "新規スレッド作成画面へ", with: "検索").replacingOccurrences(of: "pinkcafe", with: "soft"),
]) func 使えるフォームがなければ何も送らない(html: String) async {
    let transport = FakeTransport([.page(html)])
    await #expect(throws: PostError.noThreadForm) { try await poster(transport).create(newThread, board: board) }
    #expect(await transport.posts.isEmpty)
}

@Test func 作成画面がエラーなら理由を返し立てない() async throws {
    let error = Reply.page("<title>ＥＲＲＯＲ！</title><body>立てられません</body>")
    let transport = FakeTransport([.page(screenForm), error])
    #expect(try await poster(transport).create(newThread, board: pink) == .failure(message: "立てられません"))
    #expect(await transport.posts.count == 1)
}

@Test func 作成画面にフォームがなければ立てない() async {
    let transport = FakeTransport([.page(screenForm), .page(screenForm)])
    await #expect(throws: PostError.noThreadForm) { try await poster(transport).create(newThread, board: pink) }
    #expect(await transport.posts.count == 1)
}

@Test(arguments: ["other/1800000000", "soft/1", "soft/1800000000/x", "../x/1800000000", "soft", "", "https://egg.5ch.io/soft/1800000000"])
func 異常なX_PostPlaceと別の板は使わない(place: String) async throws {
    let done = Reply.page("<title>書きこみました。</title>", headers: ["X-PostPlace": place])
    let transport = FakeTransport([.page(createForm()), done])
    #expect(try await poster(transport).create(newThread, board: board) == .success(number: nil))
}

@Test func スレ立ての確認は同意の1回だけ送り返信の確認には使えない() async throws {
    let confirmPage = Reply.page("""
    <title>書き込み確認</title><body><form method="POST" action="../test/bbs.cgi?guid=ON">
    <input type="hidden" name="subject" value="題"><input type="hidden" name="MESSAGE" value="1">
    <input type="hidden" name="bbs" value="soft"><input type="submit" name="submit" value="新規スレッド作成"></form></body>
    """)
    let transport = FakeTransport([.page(createForm()), confirmPage, success])
    guard case let .confirm(_, form) = try await poster(transport).create(newThread, board: board) else {
        Issue.record("確認画面にならない")
        return
    }
    #expect(await poster(transport).confirm(form, id: id) == .failure(message: "書き込めませんでした"))
    #expect(await transport.posts.count == 1)
    #expect(await poster(transport).confirmCreation(form, board: board) == .success(number: nil))
    let posts = await transport.posts
    #expect(posts.count == 2)
    #expect(posts[1].value(forHTTPHeaderField: "Referer") == "https://egg.5ch.io/soft/")
}

private func creationFields(_ fields: [String: String], action: String = "https://egg.5ch.io/test/bbs.cgi") -> PostForm {
    PostForm(action: URL(string: action)!, fields: fields.map { .init(name: $0.key, value: $0.value) })
}

@Test(arguments: [
    creationFields(["bbs": "soft", "key": "1700000001", "subject": "題"]),
    creationFields(["bbs": "soft", "key": "1700000001"]),
    creationFields(["bbs": "soft"]), creationFields(["bbs": "soft", "subject": " "]),
    creationFields(["bbs": "other", "subject": "題"]),
    creationFields(["bbs": "soft", "subject": "題"], action: "https://example.com/test/bbs.cgi"),
]) func スレ立てでない確認のフォームは送らない(form: PostForm) async {
    let transport = FakeTransport([])
    #expect(await poster(transport).confirmCreation(form, board: board) == .failure(message: "書き込めませんでした"))
    #expect(await transport.requests.isEmpty)
}

@Test(arguments: [Reply.failure(.timedOut), .page("", status: 502)])
fileprivate func スレ立ても送った後の異常は不明で送り直さない(reply: Reply) async throws {
    let transport = FakeTransport([.page(createForm()), reply])
    #expect(try await poster(transport).create(newThread, board: board) == .unknown)
    #expect(await transport.posts.count == 1)
}
