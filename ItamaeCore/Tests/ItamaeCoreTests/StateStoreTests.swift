import Foundation
import Testing
import ItamaeCore

private let id = ThreadID(board: "soft", key: "1768580567")!

private func sample() -> AppState {
    AppState(favorites: [Board(name: "板", host: "egg.5ch.io", directory: "soft")],
             threads: [id.storageKey: ThreadRecord(title: "題", host: "egg.5ch.io", lastModified: "昔",
                                                   count: 10, readUpTo: 3, openedAt: Date())],
             drafts: [id.storageKey: Draft(name: "名", mail: "sage", message: "本文")])
}

private func withFolder(_ body: (URL, StateStore) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder, StateStore(directory: folder))
}

private func names(_ folder: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
}

private func expectCorrupted(_ json: String, _ folder: URL, _ body: () throws -> Void) throws {
    let file = folder.appending(path: "state.json")
    try Data(json.utf8).write(to: file)
    do {
        try body()
        Issue.record("失敗しませんでした: \(json)")
    } catch StateError.corrupted(let backup) {
        #expect(backup.lastPathComponent.hasPrefix("state.corrupted-"))
        #expect(backup.pathExtension == "json")
        #expect(try Data(contentsOf: backup) == Data(json.utf8))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}

@Test func 保存して読み直すと等しい() throws {
    try withFolder { folder, _ in
        let store = StateStore(directory: folder.appending(path: "まだない"))
        #expect(try store.load() == AppState())
        let state = sample()
        try store.save(state)
        #expect(try store.load() == state)
        try store.save(state)
        #expect(try store.load() == state)
    }
}

// 新しい版は項目の形が変わっているかもしれない
@Test(arguments: [#"{"schemaVersion":2}"#, #"{"schemaVersion":2,"favorites":"形が違う"}"#])
func 新しい版は読まず上書きもしない(json: String) throws {
    try withFolder { folder, store in
        let file = folder.appending(path: "state.json")
        try Data(json.utf8).write(to: file)
        #expect(throws: StateError.newerVersion(2)) { try store.load() }
        #expect(throws: StateError.newerVersion(2)) { try store.save(sample()) }
        #expect(try Data(contentsOf: file) == Data(json.utf8))
        #expect(try names(folder) == ["state.json"])
    }
}

@Test(arguments: [
    "{壊れた", "", "[]", "{}",
    #"{"schemaVersion":0,"favorites":[],"threads":{},"drafts":{}}"#,
    #"{"favorites":[],"threads":{},"drafts":{}}"#,
    #"{"schemaVersion":1}"#,
    #"{"schemaVersion":1,"favorites":[{"name":"板","host":"example.com","directory":"soft"}],"threads":{},"drafts":{}}"#,
    #"{"schemaVersion":1,"favorites":[{"name":"板","host":"egg.5ch.io","directory":"../x"}],"threads":{},"drafts":{}}"#,
    #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{"soft":{"name":"","mail":"","message":"文"}}}"#,
    #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{"soft/1/2":{"name":"","mail":"","message":"文"}}}"#,
    #"{"schemaVersion":1,"favorites":[],"threads":{"../x/1768580567":{"title":"","host":"","count":1,"readUpTo":0,"openedAt":0}},"drafts":{}}"#,
])
func 壊れていたら控えに移す(json: String) throws {
    try withFolder { folder, store in
        try expectCorrupted(json, folder) { _ = try store.load() }
        #expect(try store.load() == AppState())
    }
}

@Test func 壊れたファイルは保存でも上書きしない() throws {
    try withFolder { folder, store in
        try expectCorrupted("{壊れた", folder) { try store.save(sample()) }
        try store.save(sample())
        #expect(try names(folder).count == 2)
    }
}

@Test func 前の控えを上書きしない() throws {
    try withFolder { folder, store in
        try expectCorrupted("1つ目", folder) { _ = try store.load() }
        try expectCorrupted("2つ目", folder) { _ = try store.load() }
        let contents = try names(folder).map { try String(contentsOf: folder.appending(path: $0), encoding: .utf8) }
        #expect(contents.sorted() == ["1つ目", "2つ目"])
    }
}

// root は書き込み禁止のフォルダでも移せるので確かめられない
@Test(.enabled(if: getuid() != 0)) func 控えに移せなければ元に触れない() throws {
    try withFolder { folder, store in
        let file = folder.appending(path: "state.json")
        try Data("{壊れた".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        for action in [{ _ = try store.load() }, { try store.save(sample()) }] {
            let error = #expect(throws: (any Error).self) { try action() }
            #expect(error != nil && !(error is StateError))
        }
        #expect(try Data(contentsOf: file) == Data("{壊れた".utf8))
    }
}

@Test func 不正なスレの識別子は作れない() {
    #expect(ThreadID(board: "../x", key: "1768580567") == nil)
    #expect(ThreadID(board: "soft", key: "1/2") == nil)
    #expect(id.storageKey == "soft/1768580567")
}

@Test func 既読位置は減らさずレス数を超えない() {
    var state = sample()
    state.markRead(id, upTo: 2)
    #expect(state.threads[id.storageKey]?.readUpTo == 3)
    state.markRead(id, upTo: 7)
    #expect(state.threads[id.storageKey]?.readUpTo == 7)
    state.markRead(id, upTo: 100)
    #expect(state.threads[id.storageKey]?.readUpTo == 10)
}

@Test func 新着数() {
    var state = sample()
    #expect(state.unread(ThreadSummary(id: id, title: "題", count: 15)) == 12)
    #expect(state.unread(ThreadSummary(id: id, title: "題", count: 1)) == 0)
    let other = ThreadID(board: "soft", key: "1768580568")!
    state.markRead(other, upTo: 5)
    #expect(state.unread(ThreadSummary(id: other, title: "題", count: 15)) == nil)
}

@Test func BBSPINKのお気に入りを保存して読み直せる() throws {
    try withFolder { _, store in
        let state = AppState(favorites: [Board(name: "板", host: "mercury.bbspink.com", directory: "x")])
        try store.save(state)
        #expect(try store.load() == state)
    }
}

@Test func 自分のレスの項目がない前の形式をそのまま読む() throws {
    try withFolder { folder, store in
        let json = #"{"schemaVersion":1,"favorites":[],"drafts":{},"threads":{"soft/1768580567":{"title":"題","host":"egg.5ch.io","count":10,"readUpTo":3,"openedAt":0}}}"#
        try Data(json.utf8).write(to: folder.appending(path: "state.json"))
        var state = try store.load()
        #expect(state.threads[id.storageKey]?.readUpTo == 3 && state.threads[id.storageKey]?.mine == nil)
        state.threads[id.storageKey]?.mine = [2, 5]
        try store.save(state)
        #expect(try store.load() == state)
        #expect(try names(folder) == ["state.json"])
    }
}

@Test func 前の版のstate_jsonは板の下書きがなくても読める() throws {
    try withFolder { folder, store in
        let json = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{"soft/1768580567":{"name":"","mail":"","message":"文"}}}"#
        try Data(json.utf8).write(to: folder.appending(path: "state.json"))
        var state = try store.load()
        #expect(state.threadDrafts.isEmpty && state.drafts.count == 1 && state.gone.isEmpty)
        state.gone = ["soft/1768580567"]
        state.threadDrafts["soft"] = ThreadDraft(subject: "題", name: "名", mail: "sage", message: "本文")
        try store.save(state)
        #expect(try store.load() == state)
    }
}

@Test func 板の下書きのキーが板の名前でなければ控えに移す() throws {
    try withFolder { folder, store in
        let json = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{},"threadDrafts":{"../x":{"subject":"","name":"","mail":"","message":""}}}"#
        try expectCorrupted(json, folder) { _ = try store.load() }
    }
}

@Test func タブを保存して読み直せて前の版のファイルにはタブがない() throws {
    try withFolder { folder, store in
        var state = sample()
        state.tabs = [SavedTab(thread: id.storageKey, host: "egg.5ch.io", title: "題")]
        state.selectedTab = 0
        try store.save(state)
        #expect(try store.load() == state)

        let old = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{}}"#
        try Data(old.utf8).write(to: folder.appending(path: "state.json"))
        let loaded = try store.load()
        #expect(loaded.tabs == nil && loaded.selectedTab == nil)
    }
}

@Test func タブの不正なスレや通信先は読まない() throws {
    for tab in [#"{"thread":"soft/abc","host":"egg.5ch.io","title":""}"#,
                #"{"thread":"soft/1768580567","host":"example.com","title":""}"#] {
        try withFolder { folder, store in
            let json = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{},"tabs":["# + tab + "]}"
            try expectCorrupted(json, folder) { _ = try store.load() }
        }
    }
}

@Test func NGの項目がない前の形式をそのまま読み書き足せる() throws {
    try withFolder { folder, store in
        let json = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{},"threadDrafts":{}}"#
        try Data(json.utf8).write(to: folder.appending(path: "state.json"))
        var state = try store.load()
        #expect(state.ng.isEmpty)
        state.ng = [NGEntry(.id, "abc"), NGEntry(.word, "語")]
        try store.save(state)
        #expect(try store.load() == state)
        #expect(try names(folder) == ["state.json"])
    }
}

@Test func 過去ログの印のキーがスレの識別子でなければ控えに移す() throws {
    try withFolder { folder, store in
        let json = #"{"schemaVersion":1,"favorites":[],"threads":{},"drafts":{},"gone":["../x"]}"#
        try expectCorrupted(json, folder) { _ = try store.load() }
    }
}
