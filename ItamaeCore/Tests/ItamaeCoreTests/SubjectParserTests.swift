import Foundation
import Testing
import ItamaeCore

private func parse(_ text: String) -> [ThreadSummary] { SubjectParser.parse(CP932.encode(text), board: "test") }

@Test func スレ一覧を読める() {
    let threads = parse("1797332266.dat<>【超解像】作り物 (1)  (533)\n179517186.dat<>A &amp; B\t(85)\r\n")
    #expect(threads.map(\.title) == ["【超解像】作り物 (1)", "A & B"])
    #expect(threads.map(\.count) == [533, 85])
    #expect(threads.first?.id == ThreadID(board: "test", key: "1797332266"))
}

@Test func 形の違う行は飛ばす() {
    let lines = ["", "区切りなし (1)", "abc.dat<>題 (1)", "1797332266<>題 (1)", "1797332266.dat<>件数なし",
                 "1797332266.dat<>題 (x)", "1797332266.dat<>題 (-1)", "1797332267.dat<>残る (2)"]
    #expect(parse(lines.joined(separator: "\n")).map(\.title) == ["残る"])
}

@Test func 異常に大きいレス数は上限に切る() {
    let threads = parse("1797332266.dat<>題 (9223372036854775807)\n1797332267.dat<>題 (1002)\n")
    #expect(threads.map(\.count) == [100_000, 1002])
}

@Test func スレの識別子を検査する() throws {
    #expect(ThreadID(board: "a_B-1", key: "123456789") != nil)
    #expect(ThreadID(board: "../a", key: "123456789") == nil)
    #expect(ThreadID(board: "", key: "123456789") == nil)
    #expect(ThreadID(board: "a", key: "12345678") == nil)
    #expect(ThreadID(board: "a", key: "12345678901") == nil)
    #expect(ThreadID(board: "a", key: "１２３４５６７８９") == nil)
    #expect(throws: (any Error).self) {
        try JSONDecoder().decode(ThreadID.self, from: Data(#"{"board":"..","key":"123456789"}"#.utf8))
    }
    let id = try #require(ThreadID(board: "a", key: "1797332266"))
    #expect(try JSONDecoder().decode(ThreadID.self, from: JSONEncoder().encode(id)) == id)
    #expect(id.createdAt == Date(timeIntervalSince1970: 1_797_332_266))
}

@Test func 勢いを計算する() throws {
    let id = try #require(ThreadID(board: "a", key: "1797332266"))
    let thread = ThreadSummary(id: id, title: "題", count: 100)
    #expect(thread.momentum(now: id.createdAt + 2 * 86400) == 50)
    // 経過は 60 秒を下限にする
    #expect(thread.momentum(now: id.createdAt + 1) == 144_000)
    #expect(thread.momentum(now: id.createdAt - 100) == 144_000)
}

@Test func 半濁点で始まる題名() {
    #expect(parse("1797332266.dat<>ﾟ題 (3)\n").map(\.title) == ["ﾟ題"])
}
