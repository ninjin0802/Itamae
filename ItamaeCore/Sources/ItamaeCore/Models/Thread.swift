import Foundation

public struct ThreadID: Codable, Hashable, Sendable {
    public let board, key: String

    public init?(board: String, key: String) {
        guard isBoardDirectory(board), key.wholeMatch(of: /[0-9]{9,10}/) != nil else { return nil }
        self.board = board
        self.key = key
    }

    // 自動生成の init(from:) は検査を通らない
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard let id = ThreadID(board: try values.decode(String.self, forKey: .board),
                                key: try values.decode(String.self, forKey: .key))
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "スレの識別子が不正です"))
        }
        self = id
    }

    /// 保存するときのキー
    public var storageKey: String { "\(board)/\(key)" }

    public var createdAt: Date { Date(timeIntervalSince1970: TimeInterval(key)!) }
}

public struct ThreadSummary: Hashable, Sendable {
    public let id: ThreadID
    public let title: String
    public let count: Int

    public init(id: ThreadID, title: String, count: Int) {
        self.id = id
        self.title = title
        self.count = count
    }

    /// 1日あたりのレス数
    public func momentum(now: Date) -> Double {
        let age = now.timeIntervalSince(id.createdAt)
        // 運営のお知らせなどの先の番号は、立った時刻が分からない
        guard age > -86400 else { return 0 }
        return Double(count) * 86400 / max(age, 60)
    }
}
