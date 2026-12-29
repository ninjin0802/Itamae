import Foundation

public struct Draft: Codable, Hashable, Sendable {
    public var name, mail, message: String

    public init(name: String, mail: String, message: String) {
        self.name = name
        self.mail = mail
        self.message = message
    }
}

public struct ThreadDraft: Codable, Hashable, Sendable {
    public var subject, name, mail, message: String

    public init(subject: String, name: String, mail: String, message: String) {
        self.subject = subject
        self.name = name
        self.mail = mail
        self.message = message
    }
}

public struct ThreadRecord: Codable, Hashable, Sendable {
    public var title: String
    public var host: String
    public var lastModified: String?
    public var count: Int
    public var readUpTo: Int
    public var openedAt: Date
    /// 自分のレスの番号。前の版の state.json にないので optional にする
    public var mine: Set<Int>?
    /// 自分のレスの印を最後に付けた日時
    public var postedAt: Date?
    /// 返信として知らせたレスの番号
    public var notified: Set<Int>?

    public init(title: String, host: String, lastModified: String?, count: Int, readUpTo: Int, openedAt: Date,
                mine: Set<Int>? = nil, postedAt: Date? = nil) {
        self.title = title
        self.host = host
        self.lastModified = lastModified
        self.count = count
        self.readUpTo = readUpTo
        self.openedAt = openedAt
        self.mine = mine
        self.postedAt = postedAt
    }
}

public struct SavedTab: Codable, Hashable, Sendable {
    /// `ThreadID.storageKey`
    public var thread: String
    public var host, title: String

    public init(thread: String, host: String, title: String) {
        self.thread = thread
        self.host = host
        self.title = title
    }
}

public struct AppState: Codable, Hashable, Sendable {
    public static let currentVersion = 1

    public var schemaVersion: Int
    public var favorites: [Board]
    /// キーは `ThreadID.storageKey`
    public var threads: [String: ThreadRecord]
    /// キーは `ThreadID.storageKey`
    public var drafts: [String: Draft]
    /// スレ立ての下書き。キーは板の名前
    public var threadDrafts: [String: ThreadDraft]
    /// 開いていたタブと、選んでいたタブの位置。前の版の state.json にないので optional にする
    public var tabs: [SavedTab]?
    public var selectedTab: Int?
    /// 登録した順
    public var ng: [NGEntry]
    /// 過去ログになったスレの `ThreadID.storageKey`。開いた記録がないスレもある
    public var gone: Set<String>

    public init(schemaVersion: Int = AppState.currentVersion, favorites: [Board] = [],
                threads: [String: ThreadRecord] = [:], drafts: [String: Draft] = [:],
                threadDrafts: [String: ThreadDraft] = [:], tabs: [SavedTab]? = nil, selectedTab: Int? = nil,
                ng: [NGEntry] = [], gone: Set<String> = []) {
        self.schemaVersion = schemaVersion
        self.favorites = favorites
        self.threads = threads
        self.drafts = drafts
        self.threadDrafts = threadDrafts
        self.tabs = tabs
        self.selectedTab = selectedTab
        self.ng = ng
        self.gone = gone
    }

    // 保存されていた値は URL や保存先の組み立てに使うので、読むときに検査する
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(schemaVersion: try values.decode(Int.self, forKey: .schemaVersion),
                  favorites: try values.decode([Board].self, forKey: .favorites),
                  threads: try values.decode([String: ThreadRecord].self, forKey: .threads),
                  drafts: try values.decode([String: Draft].self, forKey: .drafts),
                  // 前の版の state.json にはない
                  threadDrafts: try values.decodeIfPresent([String: ThreadDraft].self, forKey: .threadDrafts) ?? [:],
                  tabs: try values.decodeIfPresent([SavedTab].self, forKey: .tabs),
                  selectedTab: try values.decodeIfPresent(Int.self, forKey: .selectedTab),
                  ng: try values.decodeIfPresent([NGEntry].self, forKey: .ng) ?? [],
                  gone: try values.decodeIfPresent(Set<String>.self, forKey: .gone) ?? [])
        guard favorites.allSatisfy({ isAllowedHost($0.host) && isBoardDirectory($0.directory) }),
              threads.keys.allSatisfy(Self.isStorageKey), drafts.keys.allSatisfy(Self.isStorageKey),
              threadDrafts.keys.allSatisfy(isBoardDirectory), gone.allSatisfy(Self.isStorageKey),
              (tabs ?? []).allSatisfy({ Self.isStorageKey($0.thread) && isAllowedHost($0.host) })
        else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "保存された板やスレが不正です"))
        }
    }

    private static func isStorageKey(_ key: String) -> Bool {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && ThreadID(board: String(parts[0]), key: String(parts[1])) != nil
    }

    public mutating func markRead(_ id: ThreadID, upTo: Int) {
        guard let record = threads[id.storageKey] else { return }
        threads[id.storageKey]?.readUpTo = max(record.readUpTo, min(upTo, record.count))
    }

    /// 一度も開いていないスレは nil
    public func unread(_ summary: ThreadSummary) -> Int? {
        threads[summary.id.storageKey].map { max(summary.count - $0.readUpTo, 0) }
    }
}
