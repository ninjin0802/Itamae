public struct Board: Codable, Hashable, Sendable {
    public let name, host, directory: String

    public init(name: String, host: String, directory: String) {
        self.name = name
        self.host = host
        self.directory = directory
    }
}

public struct BoardCategory: Codable, Hashable, Sendable {
    public let name: String
    public let boards: [Board]

    public init(name: String, boards: [Board]) {
        self.name = name
        self.boards = boards
    }
}
