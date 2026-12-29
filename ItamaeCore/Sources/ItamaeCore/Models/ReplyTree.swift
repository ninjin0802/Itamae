/// 返信を返信先の下に並べる
public enum ReplyTree {
    public struct Row: Hashable, Sendable {
        public let post: Post
        public let depth: Int
    }

    /// `posts` は番号順。解析済みの本文があれば `body` で渡し、二度解析しない
    public static func arrange(_ posts: [Post],
                               body: (Post) -> [PostSegment] = { PostBody.parse($0.rawBody) }) -> [Row] {
        var existing: Set<Int> = []
        var roots: [Post] = []
        var replies: [Int: [Post]] = [:]
        for post in posts {
            // 親は自分より小さい番号だけなので、循環しない
            let parent = body(post).lazy.compactMap { segment -> Int? in
                guard case .anchor(let range, _) = segment, range.count == 1, existing.contains(range.lowerBound)
                else { return nil }
                return range.lowerBound
            }.first
            if let parent { replies[parent, default: []].append(post) } else { roots.append(post) }
            existing.insert(post.number)
        }
        // 長く続く返信で落ちないように、再帰で書かない
        var rows: [Row] = []
        var stack = roots.reversed().map { Row(post: $0, depth: 0) }
        while let row = stack.popLast() {
            rows.append(row)
            stack += (replies[row.post.number] ?? []).reversed().map { Row(post: $0, depth: row.depth + 1) }
        }
        return rows
    }
}
