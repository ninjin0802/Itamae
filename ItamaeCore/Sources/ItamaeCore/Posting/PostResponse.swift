import Foundation

public enum PostOutcome: Hashable, Sendable {
    /// `number` は自分のレスの番号、`place` は立てたスレ。分からなければ nil
    case success(number: Int?, place: ThreadID? = nil)
    case confirm(message: String, form: PostForm)
    case failure(message: String)
    /// 書き込めたか分からない
    case unknown
}

public enum PostResponse {
    static let failed = "書き込めませんでした"

    public static func parse(_ data: Data, status: Int, pageURL: URL, resnum: String? = nil, place: ThreadID? = nil) -> PostOutcome {
        if status >= 500 || (300..<400).contains(status) { return .unknown }
        let html = CP932.decode(data)

        // 本文には利用者や他人の言葉が入るので、判定はタイトルと 2ch_X の目印だけで行う
        var marks: Set<String> = []
        let visible = html.replacing(htmlToken) { match in
            if let comment = match.1,
               let mark = comment.wholeMatch(of: /\s*2ch_X:([A-Za-z]+)\s*/.matchingSemantics(.unicodeScalar)) {
                marks.insert(String(mark.1))
            }
            // タグは残し、コメントと script / style は落とす
            return match.3 == nil ? "" : String(match.0)
        }
        let titlePattern = /<title[^>]*>(.*?)<\/title>/.ignoresCase().dotMatchesNewlines().matchingSemantics(.unicodeScalar)
        if let title = visible.firstMatch(of: titlePattern)?.1 {
            for (word, mark) in [("書きこみました", "true"), ("書き込み確認", "cookie"), ("ＥＲＲＯＲ", "error")]
            where title.contains(word) {
                marks.insert(mark)
            }
        }

        let bodyPattern = /<body\b[^>]*>(.*?)(?:<\/body>|\z)/.ignoresCase().dotMatchesNewlines().matchingSemantics(.unicodeScalar)
        let text = HTMLText.plain(String(visible.firstMatch(of: bodyPattern)?.1 ?? ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let message = text.isEmpty ? failed : text

        if (400..<500).contains(status) { return .failure(message: message) }
        // 目印がない、または食い違うときは成功にしない
        switch marks.count == 1 ? marks.first : nil {
        case "true": return .success(number: resnum.flatMap { Int($0) }.flatMap { $0 > 0 ? $0 : nil }, place: place)
        case "cookie":
            guard let form = PostForm.parse(data, pageURL: pageURL) else { return .failure(message: message) }
            return .confirm(message: message, form: form)
        case "error": return .failure(message: message)
        default: return .unknown
        }
    }
}
