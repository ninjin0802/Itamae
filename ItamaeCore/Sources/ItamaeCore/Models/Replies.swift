public enum Replies {
    /// `after` より後のレスのうち、自分のレスへの返信。`>>1-100` のような範囲と、自分で書いたレスは数えない
    public static func to(_ mine: Set<Int>, in posts: [Post], after: Int) -> [Post] {
        guard !mine.isEmpty else { return [] }
        return posts.filter { post in
            post.number > after && !mine.contains(post.number) && PostBody.parse(post.rawBody).contains {
                if case .anchor(let range, _) = $0 { range.count == 1 && mine.contains(range.lowerBound) } else { false }
            }
        }
    }
}
