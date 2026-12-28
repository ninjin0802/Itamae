import Foundation

public struct LogStore: Sendable {
    private let logs: URL

    public init(directory: URL) {
        logs = directory.appending(path: "logs", directoryHint: .isDirectory)
    }

    public func data(for id: ThreadID) throws -> Data? {
        do { return try Data(contentsOf: file(id)) } catch CocoaError.fileReadNoSuchFile { return nil }
    }

    public func contains(_ id: ThreadID) -> Bool {
        FileManager.default.fileExists(atPath: file(id).path)
    }

    public func save(_ data: Data, for id: ThreadID) throws {
        let file = file(id)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }

    public func totalBytes() throws -> Int {
        do {
            // Finder が作るファイルなどは数えない
            return try FileManager.default.subpathsOfDirectory(atPath: logs.path)
                .filter { $0.hasSuffix(".dat") }
                .reduce(0) { total, path in
                    let attributes = try FileManager.default.attributesOfItem(atPath: logs.appending(path: path).path)
                    return total + (attributes[.size] as? Int ?? 0)
                }
        } catch CocoaError.fileReadNoSuchFile {
            return 0
        }
    }

    public func removeAll() throws {
        do { try FileManager.default.removeItem(at: logs) } catch CocoaError.fileNoSuchFile {}
    }

    private func file(_ id: ThreadID) -> URL {
        logs.appending(path: "\(id.board)/\(id.key).dat")
    }
}
