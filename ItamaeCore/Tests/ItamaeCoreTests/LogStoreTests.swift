import Foundation
import Testing
import ItamaeCore

@Test func ログの保存と合計と全削除() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = LogStore(directory: folder)
    let first = ThreadID(board: "soft", key: "1768580567")!
    let second = ThreadID(board: "news", key: "1768580567")!

    #expect(try store.data(for: first) == nil)
    #expect(try store.totalBytes() == 0)
    #expect(!store.contains(first))
    try store.removeAll()

    try store.save(Data("abc".utf8), for: first)
    try store.save(Data("abcd\n".utf8), for: first)
    try store.save(Data("xy".utf8), for: second)
    #expect(store.contains(first))
    #expect(try store.data(for: first) == Data("abcd\n".utf8))
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "logs/soft/1768580567.dat").path))
    #expect(try store.totalBytes() == 7)

    let state = StateStore(directory: folder)
    try state.save(AppState())
    #expect(try store.totalBytes() == 7)
    try store.removeAll()
    #expect(try store.data(for: first) == nil)
    #expect(try store.totalBytes() == 0)
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: "state.json").path))
}
