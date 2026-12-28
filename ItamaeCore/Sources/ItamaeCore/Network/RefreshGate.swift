import Foundation

public actor RefreshGate<Key: Hashable & Sendable> {
    private var records: [Key: (at: Date, failures: Int)] = [:]

    public init() {}

    public func waitTime(for id: Key, now: Date) -> TimeInterval {
        guard let record = records[id] else { return 0 }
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
