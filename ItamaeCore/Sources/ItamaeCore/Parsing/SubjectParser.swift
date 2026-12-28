import Foundation

public enum SubjectParser {
    public static func parse(_ data: Data, board: String) -> [ThreadSummary] {
        data.split(separator: 0x0A).compactMap { bytes in
            // 例: 1795171864.dat<>スレ名  (85)
            let line = CP932.decode(bytes)
            guard let match = line.wholeMatch(of: /([0-9]+)\.dat<>(.*)\(([0-9]+)\)\s*/.matchingSemantics(.unicodeScalar)),
                  let id = ThreadID(board: board, key: String(match.1)),
                  let count = Int(match.3)
            else { return nil }
            let title = String(match.2).trimmingCharacters(in: .whitespaces)
            return ThreadSummary(id: id, title: HTMLText.unescape(title), count: count)
        }
    }
}
