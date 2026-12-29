import Foundation

public actor RefreshGate<Key: Hashable & Sendable> {
    private var records: [Key: (at: Date, failures: Int)] = [:]

    public init() {}

    /// `success` は成功の後にあける秒数。失敗の後は `floor` より短くしない
    public func waitTime(for id: Key, now: Date, success: TimeInterval = 10, floor: TimeInterval = 0) -> TimeInterval {
        guard var record = records[id] else { return 0 }
        // 時計が戻されたら今から数え直す。切るだけだと、時計が追いつくまで待ちが終わらない
        record.at = min(record.at, now)
        records[id] = record
        let interval = record.failures == 0 ? success : max(min(10 * pow(2, Double(record.failures - 1)), 300), floor)
        return max(record.at.addingTimeInterval(interval).timeIntervalSince(now), 0)
    }

    public func recordSuccess(_ id: Key, now: Date) {
        records[id] = (now, 0)
    }

    public func recordFailure(_ id: Key, now: Date) {
        records[id] = (now, (records[id]?.failures ?? 0) + 1)
    }
}
