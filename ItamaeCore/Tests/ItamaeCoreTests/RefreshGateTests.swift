import Foundation
import Testing
import ItamaeCore

private let id = ThreadID(board: "soft", key: "1768580567")!
private let start = Date(timeIntervalSince1970: 1_000_000)

@Test func 成功の後は10秒あける() async {
    let gate = RefreshGate<ThreadID>()
    #expect(await gate.waitTime(for: id, now: start) == 0)
    await gate.recordSuccess(id, now: start)
    #expect(await gate.waitTime(for: id, now: start) == 10)
    #expect(await gate.waitTime(for: id, now: start + 4) == 6)
    #expect(await gate.waitTime(for: id, now: start + 11) == 0)
    #expect(await gate.waitTime(for: ThreadID(board: "soft", key: "1768580568")!, now: start) == 0)
}

@Test func 失敗のたびに延ばし成功で戻す() async {
    let gate = RefreshGate<ThreadID>()
    for expected: TimeInterval in [10, 20, 40, 80, 160, 300, 300] {
        await gate.recordFailure(id, now: start)
        #expect(await gate.waitTime(for: id, now: start) == expected)
    }
    await gate.recordSuccess(id, now: start)
    #expect(await gate.waitTime(for: id, now: start) == 10)
    await gate.recordFailure(id, now: start)
    #expect(await gate.waitTime(for: id, now: start) == 10)
}

@Test func 時計が戻っても決めた間隔より長く待たせない() async {
    let gate = RefreshGate<ThreadID>()
    await gate.recordSuccess(id, now: start)
    #expect(await gate.waitTime(for: id, now: start - 3600) == 10)
    #expect(await gate.waitTime(for: id, now: start - 3590) == 0)
}

@Test func 成功の後の間隔は指定でき失敗の後は下限より短くしない() async {
    let gate = RefreshGate<ThreadID>()
    await gate.recordSuccess(id, now: start)
    #expect(await gate.waitTime(for: id, now: start, success: 1, floor: 30) == 1)
    for expected: TimeInterval in [30, 30, 40] {
        await gate.recordFailure(id, now: start)
        #expect(await gate.waitTime(for: id, now: start, success: 1, floor: 30) == expected)
    }
}
