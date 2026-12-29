import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum PostError: LocalizedError, Hashable {
    case formNotFound
    case wrongThread
    case noThreadForm

    public var errorDescription: String? {
        switch self {
        case .formNotFound: "書き込みのフォームが見つかりません"
        case .wrongThread: "書き込みのフォームが別のスレのものです"
        case .noThreadForm: "スレ立てのフォームが見つかりません"
        }
    }
}

/// どの経路でも自動では送り直さない(二重投稿を防ぐ)
public struct Poster: Sendable {
    private let transport: any HTTPTransport
    private let version: String

    public init(transport: any HTTPTransport, version: String) {
        self.transport = transport
        self.version = version
    }

    /// throw したときは、まだ送っていない
    public func submit(_ draft: Draft, host: String, id: ThreadID) async throws -> PostOutcome {
        guard isAllowedHost(host), let thread = Self.threadURL(host: host, id: id),
              let page = URL(string: "https://\(host)/test/read.cgi/\(id.board)/\(id.key)/l1")
        else { throw FetchError.invalidAddress }

        let (data, url) = try await read(request(page, referer: thread))
        guard let form = PostForm.parse(data, pageURL: url) else { throw PostError.formNotFound }
        guard form.values("bbs") == [id.board], form.values("key") == [id.key] else { throw PostError.wrongThread }

        let input = [("FROM", Self.oneLine(draft.name)), ("mail", Self.oneLine(draft.mail)),
                     ("MESSAGE", draft.message), ("submit", "書き込む")]
        return await post(Self.filled(form, input), referer: thread)
    }

    /// スレ立て。throw したときと `.failure` が作成画面のものは、まだ立てていない
    public func create(_ draft: ThreadDraft, board: Board) async throws -> PostOutcome {
        guard let page = Self.boardURL(board) else { throw FetchError.invalidAddress }
        var (data, url) = try await read(request(page, referer: page))
        // 同じページに並ぶ、既存のスレへの返信のフォームは使わない
        func isForBoard(_ form: PostForm, _ inputs: Set<String>) -> Bool {
            form.values("bbs") == [board.directory] && !inputs.contains("key")
        }
        func creationForm() -> PostForm? {
            PostForm.parse(data, pageURL: url) { isForBoard($0, $1) && $1.contains("subject") }
        }
        var form = creationForm()
        // BBSPINK は、先に作成画面へ進む
        if form == nil, let next = PostForm.parse(data, pageURL: url, where: {
            isForBoard($0, $1) && $0.values("submit") == ["新規スレッド作成画面へ"]
        }) {
            (data, url) = try await read(postRequest(next, referer: url))
            form = creationForm()
            if form == nil, case .failure(let message) = PostResponse.parse(data, status: 200, pageURL: url) {
                return .failure(message: message)
            }
        }
        guard let form else { throw PostError.noThreadForm }

        let input = [("subject", Self.oneLine(draft.subject)), ("FROM", Self.oneLine(draft.name)),
                     ("mail", Self.oneLine(draft.mail)), ("MESSAGE", draft.message), ("submit", "新規スレッド作成")]
        return await post(Self.filled(form, input), referer: url)
    }

    /// スレ立ての確認画面に同意したときだけ呼ぶ
    public func confirmCreation(_ form: PostForm, board: Board) async -> PostOutcome {
        guard PostForm.isPostAddress(form.action), let page = Self.boardURL(board),
              form.values("bbs") == [board.directory], form.values("key").isEmpty,
              form.values("subject").contains(where: { !$0.allSatisfy(\.isWhitespace) })
        else { return .failure(message: PostResponse.failed) }
        return await post(form, referer: page)
    }

    /// 利用者が確認画面の内容に同意したときだけ呼ぶ
    public func confirm(_ form: PostForm) async -> PostOutcome {
        let values = Dictionary(form.fields.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        guard PostForm.isPostAddress(form.action), let host = form.action.host(),
              let id = ThreadID(board: values["bbs"] ?? "", key: values["key"] ?? ""),
              let thread = Self.threadURL(host: host, id: id)
        else { return .failure(message: PostResponse.failed) }
        return await post(form, referer: thread)
    }

    // 送る前の取得。応答がおかしければ throw する
    private func read(_ request: URLRequest) async throws -> (Data, URL) {
        let (data, response) = try await transport.send(request)
        guard data.count <= FiveChClient.limit else { throw FetchError.tooLarge }
        guard response.statusCode == 200, let url = response.url, isAllowedHost(url.host() ?? ""),
              url.path == request.url?.path
        else { throw FetchError.http(response.statusCode) }
        return (data, url)
    }

    private func postRequest(_ form: PostForm, referer: URL) -> URLRequest {
        var request = request(form.action, referer: referer)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.encoded()
        return request
    }

    private func post(_ form: PostForm, referer: URL) async -> PostOutcome {
        // 送った後は、何が起きても書き込めた可能性が残る
        guard let (data, response) = try? await transport.send(postRequest(form, referer: referer)),
              data.count <= FiveChClient.limit,
              let url = response.url, isAllowedHost(url.host() ?? "")
        else { return .unknown }
        return PostResponse.parse(data, status: response.statusCode, pageURL: url,
                                  resnum: response.value(forHTTPHeaderField: "X-Resnum"),
                                  place: Self.place(response.value(forHTTPHeaderField: "X-PostPlace"), form: form))
    }

    private func request(_ url: URL, referer: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(UserAgent.string(version: version), forHTTPHeaderField: "User-Agent")
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        return request
    }

    // 返信には使わない。値は `<板>/<番号>` で、送った板のものだけを受け取る
    private static func place(_ value: String?, form: PostForm) -> ThreadID? {
        let parts = (value ?? "").split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard form.values("key").isEmpty, parts.count == 2, form.values("bbs") == [parts[0]] else { return nil }
        return ThreadID(board: parts[0], key: parts[1])
    }

    private static func filled(_ form: PostForm, _ input: [(String, String)]) -> PostForm {
        var fields = form.fields.filter { field in !input.contains { $0.0 == field.name } }
        fields += input.map { PostForm.Field(name: $0.0, value: $0.1) }
        return PostForm(action: form.action, fields: fields)
    }

    private static func oneLine(_ string: String) -> String {
        String(String.UnicodeScalarView(string.unicodeScalars.filter { $0 != "\r" && $0 != "\n" }))
    }

    private static func boardURL(_ board: Board) -> URL? {
        guard isAllowedHost(board.host), isBoardDirectory(board.directory) else { return nil }
        return URL(string: "https://\(board.host)/\(board.directory)/")
    }

    private static func threadURL(host: String, id: ThreadID) -> URL? {
        URL(string: "https://\(host)/test/read.cgi/\(id.board)/\(id.key)/")
    }
}
