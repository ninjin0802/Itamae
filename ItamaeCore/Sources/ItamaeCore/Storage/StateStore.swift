import Foundation

public enum StateError: LocalizedError, Equatable, Sendable {
    case newerVersion(Int)
    case corrupted(backup: URL)

    public var errorDescription: String? {
        switch self {
        case .newerVersion(let version): "新しい版のアプリで作られたデータです（形式 \(version)）"
        case .corrupted(let backup): "保存データが壊れていたため、\(backup.lastPathComponent) に移しました"
        }
    }
}

public struct StateStore: Sendable {
    private struct Header: Decodable {
        let schemaVersion: Int
    }

    private let directory: URL
    private var file: URL { directory.appending(path: "state.json") }

    public init(directory: URL) {
        self.directory = directory
    }

    public func load() throws -> AppState {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return AppState() }
        // 新しい版は項目の形が違うかもしれないので、版だけを先に読む
        guard let version = try? JSONDecoder().decode(Header.self, from: data).schemaVersion, version >= 1
        else { throw try quarantine() }
        guard version <= AppState.currentVersion else { throw StateError.newerVersion(version) }
        guard let state = try? JSONDecoder().decode(AppState.self, from: data) else { throw try quarantine() }
        return state
    }

    public func save(_ state: AppState) throws {
        // 新しい版や壊れたファイルは上書きしない
        _ = try load()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file, options: .atomic)
    }

    // 移せなければ、そのエラーを投げて元のファイルを残す
    private func quarantine() throws -> StateError {
        let backup = directory.appending(path: "state.corrupted-\(UUID().uuidString).json")
        try FileManager.default.moveItem(at: file, to: backup)
        return .corrupted(backup: backup)
    }
}
