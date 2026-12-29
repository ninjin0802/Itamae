import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct SearchResult: Equatable, Sendable {
    public let link: ThreadLink
    public let title, board: String
    public let count: Int?
}

public enum SearchError: LocalizedError, Equatable {
    case invalid, tooLarge, http(Int)
    /// 次に送れるまでの秒数
    case wait(Int)

    public var errorDescription: String? {
        switch self {
        case .invalid: "検索結果の形式が正しくありません"
        case .tooLarge: "応答が大きすぎます"
        case .http(let status): "検索できませんでした（\(status)）"
        case .wait(let seconds): "あと \(seconds) 秒で検索できます"
        }
    }
}

/// スレッドタイトル検索の RSS の解析。外から来た内容なので、実体の宣言があるものは読まない
public enum SearchFeed {
    public static func parse(_ data: Data) throws -> [SearchResult] {
        // UTF-16 などで宣言を隠せないように、UTF-8 の文字だけを受け付ける
        guard !data.contains(0), let string = String(data: data, encoding: .utf8),
              !string.contains("<!DOCTYPE"), !string.contains("<!ENTITY")
        else { throw SearchError.invalid }
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        let feed = Feed()
        parser.delegate = feed
        guard parser.parse(), feed.root == "rss" else { throw SearchError.invalid }
        return feed.items.compactMap(result)
    }

    private static func result(_ item: [String: String]) -> SearchResult? {
        guard let url = item["guid"].flatMap({ URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }),
              ["http", "https"].contains(url.scheme?.lowercased()), let link = PostBody.threadLink(url)
        else { return nil }
        // 例: 題名  (5)
        var title = (item["title"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var count: Int?
        if let match = title.wholeMatch(of: /(.*)\(([0-9]+)\)/) {
            count = Int(match.2)
            title = String(match.1).trimmingCharacters(in: .whitespaces)
        }
        return SearchResult(link: link, title: title, board: item["category"] ?? link.id.board, count: count)
    }

    private final class Feed: NSObject, XMLParserDelegate {
        var root: String?
        var items: [[String: String]] = []
        private var item: [String: String]?
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            if root == nil { root = name }
            if name == "item" { item = [:] }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if item != nil { text += string }
        }

        func parser(_ parser: XMLParser, foundCDATA data: Data) {
            if item != nil { text += String(data: data, encoding: .utf8) ?? "" }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if name == "item", let item {
                items.append(item)
                self.item = nil
            } else {
                item?[name] = text
            }
            text = ""
        }
    }
}

/// 個人が運営するサイトなので、間隔をあけ、同じ言葉は使い回す
public actor TitleSearch {
    public static let limit = 2 * 1024 * 1024
    static let interval: TimeInterval = 10
    static let lifetime: TimeInterval = 60

    private let transport: any HTTPTransport
    private let version: String
    private var sent: Date?
    private var cache: [String: (at: Date, results: [SearchResult])] = [:]

    public init(transport: any HTTPTransport, version: String) {
        self.transport = transport
        self.version = version
    }

    /// ブラウザで同じ検索を開くアドレス
    public nonisolated static func page(_ word: String) -> URL {
        // `+` は空白と読まれるので、記号はすべて符号にする
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return URL(string: "https://ff5ch.syoboi.jp/?q=" + (word.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""))!
    }

    public func search(_ word: String, now: Date) async throws -> [SearchResult] {
        cache = cache.filter { now.timeIntervalSince($0.value.at) < Self.lifetime }
        if let found = cache[word] { return found.results }
        // 時計が戻されたら今から数え直す
        sent = sent.map { min($0, now) }
        let wait = sent.map { Self.interval - now.timeIntervalSince($0) } ?? 0
        guard wait <= 0 else { throw SearchError.wait(Int(wait.rounded(.up))) }
        sent = now
        var request = URLRequest(url: URL(string: Self.page(word).absoluteString + "&alt=rss")!,
                                 cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("Itamae/\(version)", forHTTPHeaderField: "User-Agent")
        // shortcut: 受け取り終えてから大きさを調べる。メモリが問題になったら受信中に打ち切る
        let (data, response) = try await transport.send(request)
        guard response.statusCode == 200 else { throw SearchError.http(response.statusCode) }
        guard data.count <= Self.limit else { throw SearchError.tooLarge }
        let results = try SearchFeed.parse(data)
        cache[word] = (now, results)
        return results
    }
}
