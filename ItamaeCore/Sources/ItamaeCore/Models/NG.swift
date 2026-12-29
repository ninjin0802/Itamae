import Foundation

public struct NGEntry: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case id, name, word }

    public let kind: Kind
    public let value: String

    public init(_ kind: Kind, _ value: String) {
        self.kind = kind
        self.value = value
    }

    /// 空白だけの登録は、何にでも当てはまるので使わない
    public var isBlank: Bool { value.allSatisfy(\.isWhitespace) }
}

public enum NG {
    /// 隠すレスの番号と、当てはまった種類
    public static func matches(_ posts: [Post], _ entries: [NGEntry], mine: Set<Int> = []) -> [Int: NGEntry.Kind] {
        let entries = entries.filter { !$0.isBlank }
        func values(_ kind: NGEntry.Kind) -> [String] { entries.filter { $0.kind == kind }.map(\.value) }
        let ids = Set(values(.id)), names = Set(values(.name))
        // 文字単位の検索は 1000 レス × 200 語で遅いので、小文字にそろえてバイト列で探す
        let words = values(.word).map { Data($0.lowercased().utf8) }
        guard !entries.isEmpty else { return [:] }
        var found: [Int: NGEntry.Kind] = [:]
        for post in posts where !mine.contains(post.number) {
            if let id = post.id, ids.contains(id) {
                found[post.number] = .id
            } else if names.contains(post.name) {
                found[post.number] = .name
            } else if !words.isEmpty {
                let body = Data(PostBody.plainText(post.rawBody).lowercased().utf8)
                if words.contains(where: { body.range(of: $0) != nil }) { found[post.number] = .word }
            }
        }
        return found
    }
}
