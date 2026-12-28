import Foundation

public enum DatParser {
    public static func parse(_ data: Data) -> ThreadLog {
        // CP932 の2バイト目に 0x0A は現れないので、変換の前に行へ分けられる
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
        if lines.last?.isEmpty == true { lines.removeLast() }

        var title = ""
        let posts = lines.enumerated().map { index, bytes in
            let line = CP932.decode(bytes)
            // 文字単位で探すと、直後の ﾟ や ﾞ が > と結合して区切りを見落とす
            let fields = line.split(separator: /<>/.matchingSemantics(.unicodeScalar), omittingEmptySubsequences: false)
                .map(String.init)
            // 壊れた行も落とすと、後ろのレス番号がずれる
            guard fields.count >= 4 else {
                return Post(number: index + 1, name: "", mail: "", date: "", id: nil, rawBody: line)
            }
            if index == 0, fields.count > 4 { title = HTMLText.unescape(fields[4]) }

            var date = fields[2][...]
            var id: String?
            if let range = date.range(of: "ID:") {
                let value = date[range.upperBound...].prefix { !$0.isWhitespace }
                if !value.isEmpty { id = String(value) }
                date = date[..<range.lowerBound]
            }
            return Post(number: index + 1, name: HTMLText.plain(fields[0]), mail: HTMLText.unescape(fields[1]),
                        date: date.trimmingCharacters(in: .whitespaces), id: id, rawBody: fields[3])
        }
        return ThreadLog(title: title, posts: posts)
    }
}
