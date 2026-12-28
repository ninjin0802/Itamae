import Foundation

public actor RefreshGate {
    private var records: [ThreadID: (at: Date, failures: Int)] = [:]

    public init() {}

    public func waitTime(for id: ThreadID, now: Date) -> TimeInterval {
        guard let record = records[id] else { return 0 }
        let interval = min(10 * pow(2, Double(max(record.failures - 1, 0))), 300)
        return max(record.at.addingTimeInterval(interval).timeIntervalSince(now), 0)
    }

    public func recordSuccess(_ id: ThreadID, now: Date) {
        records[id] = (now, 0)
    }

    public func recordFailure(_ id: ThreadID, now: Date) {
        records[id] = (now, (records[id]?.failures ?? 0) + 1)
    }
}
