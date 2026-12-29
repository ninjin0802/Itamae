import Foundation

public actor RefreshGate<Key: Hashable & Sendable> {
    private var records: [Key: (at: Date, failures: Int)] = [:]

    public init() {}

    public func waitTime(for id: Key, now: Date) -> TimeInterval {
        guard var record = records[id] else { return 0 }
        // 時計が戻されたら今から数え直す。切るだけだと、時計が追いつくまで待ちが終わらない
        record.at = min(record.at, now)
        records[id] = record
        let interval = min(10 * pow(2, Double(max(record.failures - 1, 0))), 300)
        return max(record.at.addingTimeInterval(interval).timeIntervalSince(now), 0)
    }

    public func recordSuccess(_ id: Key, now: Date) {
        records[id] = (now, 0)
    }

    public func recordFailure(_ id: Key, now: Date) {
        records[id] = (now, (records[id]?.failures ?? 0) + 1)
    }
}
