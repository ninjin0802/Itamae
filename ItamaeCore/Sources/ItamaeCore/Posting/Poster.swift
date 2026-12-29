import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum PostError: LocalizedError, Hashable {
    case formNotFound
    case wrongThread

    public var errorDescription: String? {
        switch self {
        case .formNotFound: "書き込みのフォームが見つかりません"
        case .wrongThread: "書き込みのフォームが別のスレのものです"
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

        let (data, response) = try await transport.send(request(page, referer: thread))
        guard data.count <= FiveChClient.limit else { throw FetchError.tooLarge }
        guard response.statusCode == 200, let url = response.url, isAllowedHost(url.host() ?? ""), url.path == page.path
        else { throw FetchError.http(response.statusCode) }
        guard let form = PostForm.parse(data, pageURL: url) else { throw PostError.formNotFound }
        func values(_ name: String) -> [String] { form.fields.filter { $0.name == name }.map(\.value) }
        guard values("bbs") == [id.board], values("key") == [id.key] else { throw PostError.wrongThread }

        func oneLine(_ string: String) -> String {
            String(String.UnicodeScalarView(string.unicodeScalars.filter { $0 != "\r" && $0 != "\n" }))
        }
        let input = [("FROM", oneLine(draft.name)), ("mail", oneLine(draft.mail)),
                     ("MESSAGE", draft.message), ("submit", "書き込む")]
        var fields = form.fields.filter { field in !input.contains { $0.0 == field.name } }
        fields += input.map { PostForm.Field(name: $0.0, value: $0.1) }
        return await post(PostForm(action: form.action, fields: fields), referer: thread)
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

    private func post(_ form: PostForm, referer: URL) async -> PostOutcome {
        var request = request(form.action, referer: referer)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.encoded()
        // 送った後は、何が起きても書き込めた可能性が残る
        guard let (data, response) = try? await transport.send(request), data.count <= FiveChClient.limit,
              let url = response.url, isAllowedHost(url.host() ?? "")
        else { return .unknown }
        return PostResponse.parse(data, status: response.statusCode, pageURL: url,
                                  resnum: response.value(forHTTPHeaderField: "X-Resnum"))
    }

    private func request(_ url: URL, referer: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(UserAgent.string(version: version), forHTTPHeaderField: "User-Agent")
        request.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
        return request
    }

    private static func threadURL(host: String, id: ThreadID) -> URL? {
        URL(string: "https://\(host)/test/read.cgi/\(id.board)/\(id.key)/")
    }
}
