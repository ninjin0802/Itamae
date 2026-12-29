import Testing
import ItamaeCore

@Test func 自分のレスへの新しい返信だけを選ぶ() {
    let bodies = ["自分", "&gt;&gt;1 読んだ後の返信", "&gt;&gt;1 新しい返信", "&gt;&gt;1-3 範囲", "&gt;&gt;1 自分の返信",
                  "&gt;&gt;2 他人あて", "&gt;&gt;9 &gt;&gt;5 後ろの方", "返信なし"]
    let posts = bodies.enumerated().map {
        Post(number: $0.offset + 1, name: "", mail: "", date: "", id: nil, rawBody: $0.element)
    }
    #expect(Replies.to([1, 5], in: posts, after: 2).map(\.number) == [3, 7])
    #expect(Replies.to([], in: posts, after: 0).isEmpty)
}
