import Foundation

public struct ThreadLink: Hashable, Sendable {
    public let host: String
    public let id: ThreadID

    public init(host: String, id: ThreadID) {
        self.host = host
        self.id = id
    }
}

public enum PostSegment: Hashable, Sendable {
    case text(String)
    case anchor(ClosedRange<Int>, label: String)
    case link(URL, label: String)
    case thread(ThreadLink, label: String)
}

public enum PostBody {
    public static func plainText(_ rawBody: String) -> String {
        // dat が本文の前後に付ける空白。直後の ﾞ と結合するので unicodeScalar の単位で除く
        var body = rawBody.unicodeScalars[...]
        if body.first == " " { body.removeFirst() }
        if body.last == " " { body.removeLast() }
        // dat は改行の前後にも空白を1つずつ付ける。2つ目以降は AA の字下げなので残す
        let lines = String(body).replacing(/\ ?<br\s*\/?>\ ?/.ignoresCase().matchingSemantics(.unicodeScalar), with: "\n")
        return HTMLText.plain(lines)
    }

    /// 空白と改行を除いて、送った本文とレスの本文が同じか
    public static func isSameText(_ message: String, _ rawBody: String) -> Bool {
        bare(CP932.delivered(message)) == bare(plainText(rawBody))
    }

    /// 空白を除いて、送った題名とスレ一覧の題名が同じか
    public static func isSameTitle(_ subject: String, _ title: String) -> Bool {
        bare(CP932.delivered(subject)) == bare(title)
    }

    private static func bare(_ string: String) -> [Unicode.Scalar] {
        string.unicodeScalars.filter { !$0.properties.isWhitespace }
    }

    public static func parse(_ rawBody: String) -> [PostSegment] {
        let plain = plainText(rawBody)
        let scalars = plain.unicodeScalars
        let token = />>([0-9]+)(?:-([0-9]+))?|h?ttps?:\/\/[^\s<>"。、「」（）]+/.matchingSemantics(.unicodeScalar)
        var segments: [PostSegment] = []
        var done = plain.startIndex

        for match in plain.matches(of: token) {
            let segment: PostSegment
            var end = match.range.upperBound
            if let first = match.1 {
                guard let from = Int(first), let to = match.2.map({ Int($0) }) ?? from, from >= 1, from <= to else { continue }
                segment = .anchor(from...to, label: String(match.0))
            } else {
                var label = match.0.unicodeScalars
                // 開き括弧と対にならない閉じ括弧は、文の側のもの
                var extra = label.count { $0 == ")" } - label.count { $0 == "(" }
                while extra > 0, label.last == ")" {
                    label.removeLast()
                    extra -= 1
                }
                end = label.endIndex
                let text = String(label)
                let full = text.hasPrefix("t") ? "h" + text : text
                guard let url = URL(string: full), url.host()?.isEmpty == false else { continue }
                segment = threadLink(url).map { .thread($0, label: text) } ?? .link(url, label: text)
            }
            if done < match.range.lowerBound { segments.append(.text(String(scalars[done..<match.range.lowerBound]))) }
            segments.append(segment)
            done = end
        }
        if done < plain.endIndex { segments.append(.text(String(scalars[done...]))) }
        return segments
    }

    private static func threadLink(_ url: URL) -> ThreadLink? {
        // ホスト名はそのまま接続先になるので、使える文字を限る
        guard let host = url.host()?.lowercased() else { return nil }
        let server: String
        if let name = host.wholeMatch(of: /((?:[a-z0-9\-]+\.)+5ch)\.(?:io|net)/)?.1 {
            server = name + ".io"
        } else if host.wholeMatch(of: /(?:[a-z0-9\-]+\.)+bbspink\.com/) != nil {
            server = host
        } else {
            return nil
        }
        let path = url.path().split(separator: "/")
        guard path.count >= 4, path[0] == "test", path[1] == "read.cgi",
              let id = ThreadID(board: String(path[2]), key: String(path[3]))
        else { return nil }
        return ThreadLink(host: server, id: id)
    }
}
