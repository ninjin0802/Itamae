import Testing
@testable import ItamaeCore

private func posts(_ bodies: [Int: String]) -> [Post] {
    bodies.keys.sorted().map { Post(number: $0, name: "", mail: "", date: "", id: nil, rawBody: bodies[$0]!) }
}

private func arrange(_ bodies: [Int: String]) -> [[Int]] {
    ReplyTree.arrange(posts(bodies)).map { [$0.post.number, $0.depth] }
}

struct ReplyTreeTests {
    @Test func 返信がなければ番号順で全部左端() {
        #expect(arrange([1: "a", 2: "b", 3: "c"]) == [[1, 0], [2, 0], [3, 0]])
        #expect(ReplyTree.arrange([]).isEmpty)
    }

    @Test func 返信は返信先のすぐ下で同じ親への返信は番号順() {
        #expect(arrange([4: "注文した", 5: "&gt;&gt;4 これかな", 6: "別の話", 7: "&gt;&gt;5", 8: "&gt;&gt;4"])
            == [[4, 0], [5, 1], [7, 2], [8, 1], [6, 0]])
    }

    @Test func 複数の返信先は最初の実際にある小さい番号() {
        #expect(arrange([1: "", 2: "", 3: "&gt;&gt;2 &gt;&gt;1"]) == [[1, 0], [2, 0], [3, 1]])
        #expect(arrange([1: "", 2: "&gt;&gt;9 &gt;&gt;2 &gt;&gt;1-2 &gt;&gt;1", 3: ""]) == [[1, 0], [2, 1], [3, 0]])
    }

    @Test func 範囲と自分と後と存在しない番号は親にしない() {
        #expect(arrange([1: "&gt;&gt;2", 2: "&gt;&gt;2", 3: "&gt;&gt;1-2", 4: "&gt;&gt;99"])
            == [[1, 0], [2, 0], [3, 0], [4, 0]])
    }

    @Test func あぼーんで空の本文と抜けた番号() {
        #expect(arrange([1: "", 3: "&gt;&gt;2", 5: "&gt;&gt;3", 9: ""]) == [[1, 0], [3, 0], [5, 1], [9, 0]])
    }

    @Test func 千段続く返信でも落ちず深さは最後まで数える() {
        let rows = ReplyTree.arrange(posts(Dictionary(uniqueKeysWithValues: (1...1000).map { ($0, "&gt;&gt;\($0 - 1)") })))
        #expect(rows.map(\.post.number) == Array(1...1000))
        #expect(rows.map(\.depth) == Array(0...999))
    }
}
