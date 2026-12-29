import Foundation
import Testing
import ItamaeCore

private func thread(_ key: String, _ title: String, _ count: Int) -> ThreadSummary {
    ThreadSummary(id: ThreadID(board: "soft", key: key)!, title: title, count: count)
}

private let now = Date(timeIntervalSince1970: 2_000_000_000)
// 勢い: a < b == c < d
private let threads = [
    thread("1000000000", "Mac の話", 100),
    thread("1900000000", "ＭＡＣ 総合", 50),
    thread("1900000000", "Windows", 50),
    thread("1999913600", "新スレ", 10),
]

private func titles(_ sort: ThreadSort, _ filter: String = "", _ list: [ThreadSummary] = threads,
                    ascending: Bool = false) -> [String] {
    ThreadList.arrange(list, sort: sort, ascending: ascending, filter: filter, now: now).map(\.title)
}

@Test func 並べ替えは多い順で同じ値は受け取った順() {
    #expect(titles(.momentum) == ["新スレ", "ＭＡＣ 総合", "Windows", "Mac の話"])
    #expect(titles(.count) == ["Mac の話", "ＭＡＣ 総合", "Windows", "新スレ"])
    #expect(titles(.number) == ["Mac の話", "ＭＡＣ 総合", "Windows", "新スレ"])
    #expect(titles(.number, "", threads.reversed()) == ["新スレ", "Windows", "ＭＡＣ 総合", "Mac の話"])
    // 同じ値がたくさんあっても順番が崩れない
    let many = (0..<100).map { thread("1900000000", "\($0)", 1) }
    #expect(titles(.count, "", many) == many.map(\.title))
    #expect(titles(.momentum, "", many) == many.map(\.title))
}

@Test(arguments: [
    (ThreadSort.momentum, false, ["新スレ", "ＭＡＣ 総合", "Windows", "Mac の話"]),
    (.momentum, true, ["Mac の話", "ＭＡＣ 総合", "Windows", "新スレ"]),
    (.count, false, ["Mac の話", "ＭＡＣ 総合", "Windows", "新スレ"]),
    (.count, true, ["新スレ", "ＭＡＣ 総合", "Windows", "Mac の話"]),
    (.number, false, ["Mac の話", "ＭＡＣ 総合", "Windows", "新スレ"]),
    (.number, true, ["新スレ", "Windows", "ＭＡＣ 総合", "Mac の話"]),
]) func 並び順ごとの昇順と降順で同じ値は板の順(sort: ThreadSort, ascending: Bool, expected: [String]) {
    #expect(titles(sort, ascending: ascending) == expected)
    #expect(titles(sort, "mac", ascending: ascending) == expected.filter { $0 == "Mac の話" || $0 == "ＭＡＣ 総合" })
    let many = (0..<100).map { thread("1900000000", "\($0)", 1) }
    let order = sort == .number && ascending ? many.reversed() : many
    #expect(titles(sort, "", many, ascending: ascending) == order.map(\.title))
}

@Test(arguments: ["mac", "ＭＡＣ", "　mAc \n"]) func 絞り込みは大文字小文字と全角半角と前後の空白を区別しない(filter: String) {
    #expect(titles(.number, filter) == ["Mac の話", "ＭＡＣ 総合"])
}

@Test func 絞り込みが空なら全件で当たらなければ0件() {
    #expect(titles(.number, " 　").count == 4)
    #expect(titles(.number, "linux").isEmpty)
}

@Test func 並べ方は保存できる名前を持つ() {
    #expect(ThreadSort.allCases.map(\.rawValue) == ["momentum", "number", "count"])
}

@Test func 一日以上先のスレ番号は勢いを0にする() {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func momentum(_ key: String) -> Double {
        ThreadSummary(id: ThreadID(board: "soft", key: key)!, title: "", count: 10).momentum(now: now)
    }
    #expect(momentum("1800086400") == 0 && momentum("9240000000") == 0)
    // 時計のずれの範囲は今までどおり
    #expect(momentum("1800086399") == 14400)
}
