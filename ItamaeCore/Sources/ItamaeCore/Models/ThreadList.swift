import Foundation

public enum ThreadSort: String, CaseIterable, Codable, Sendable {
    case momentum, number, count
}

public enum ThreadList {
    public static func arrange(_ threads: [ThreadSummary], sort: ThreadSort, ascending: Bool = false, filter: String,
                               now: Date) -> [ThreadSummary] {
        let word = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = word.isEmpty ? threads : threads.filter {
            $0.title.range(of: word, options: [.caseInsensitive, .widthInsensitive]) != nil
        }
        let value: (ThreadSummary) -> Double
        switch sort {
        case .momentum: value = { $0.momentum(now: now) }
        case .count: value = { Double($0.count) }
        case .number: return ascending ? found.reversed() : found
        }
        // 標準の sort は順番の保持を約束していないので、元の位置も比べる
        return found.enumerated()
            .sorted {
                let (left, right) = (value($0.element), value($1.element))
                // 同じ値は、どちらの向きでも板の順
                if left == right { return $0.offset < $1.offset }
                return ascending ? left < right : left > right
            }
            .map(\.element)
    }
}
