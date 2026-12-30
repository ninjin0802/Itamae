import Foundation
import ItamaeCore
import Observation

@MainActor @Observable final class Preferences {
    enum Appearance: String, CaseIterable { case auto, light, dark }
    enum LineSpacing: String, CaseIterable { case narrow, standard, wide }
    enum MediaDisplay: String, CaseIterable { case all, known, none }
    /// レスはその反対側
    enum ThreadListPosition: String, CaseIterable { case left, top, right, bottom }
    private enum Key: String, CaseIterable {
        case appearance, fontName, fontSize, lineSpacing, accent, compactRows, threadSort, threadAscending, showsTree
        case autoRefresh, refreshInterval, mediaDisplay, hidesNG, notifiesReplies
        case threadListPosition, shortcuts
    }

    static let fontSizes: ClosedRange<Double> = 10...30
    static let refreshIntervals: ClosedRange<Double> = 1...10

    var appearance: Appearance { didSet { save(appearance.rawValue, .appearance) } }
    /// nil はシステムフォント
    var fontName: String? { didSet { save(fontName, .fontName) } }
    var fontSize: Double {
        didSet {
            if fontSize != Self.clamped(fontSize) { fontSize = Self.clamped(fontSize) }
            save(Self.clamped(fontSize), .fontSize)
        }
    }
    var lineSpacing: LineSpacing { didSet { save(lineSpacing.rawValue, .lineSpacing) } }
    /// nil は macOS の設定に合わせる
    var accent: String? { didSet { save(accent, .accent) } }
    var compactRows: Bool { didSet { save(compactRows, .compactRows) } }
    var threadSort: ThreadSort { didSet { save(threadSort.rawValue, .threadSort) } }
    var threadAscending: Bool { didSet { save(threadAscending, .threadAscending) } }

    var threadListPosition: ThreadListPosition { didSet { save(threadListPosition.rawValue, .threadListPosition) } }
    var showsTree: Bool { didSet { save(showsTree, .showsTree) } }
    var autoRefresh: Bool { didSet { save(autoRefresh, .autoRefresh) } }
    /// 開いているスレの自動更新の秒数
    var refreshInterval: Double {
        didSet {
            if refreshInterval != Self.seconds(refreshInterval) { refreshInterval = Self.seconds(refreshInterval) }
            save(Self.seconds(refreshInterval), .refreshInterval)
        }
    }
    var mediaDisplay: MediaDisplay { didSet { save(mediaDisplay.rawValue, .mediaDisplay) } }
    var notifiesReplies: Bool { didSet { save(notifiesReplies, .notifiesReplies) } }

    /// NG のレスを1行に畳まず、完全に隠す
    var hidesNG: Bool { didSet { save(hidesNG, .hidesNG) } }

    /// 初期から変えたキー。操作の名前をキーにする。空文字は「なし」
    var shortcutOverrides: [String: String] {
        didSet { save(shortcutOverrides.isEmpty ? nil : shortcutOverrides, .shortcuts) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        func string(_ key: Key) -> String? { defaults.string(forKey: key.rawValue) }
        self.defaults = defaults
        appearance = string(.appearance).flatMap(Appearance.init) ?? .auto
        fontName = string(.fontName)
        fontSize = Self.clamped(defaults.object(forKey: Key.fontSize.rawValue) as? Double ?? 15)
        lineSpacing = string(.lineSpacing).flatMap(LineSpacing.init) ?? .standard
        accent = string(.accent)
        compactRows = defaults.bool(forKey: Key.compactRows.rawValue)
        threadSort = string(.threadSort).flatMap(ThreadSort.init) ?? .momentum
        threadAscending = defaults.bool(forKey: Key.threadAscending.rawValue)
        threadListPosition = string(.threadListPosition).flatMap(ThreadListPosition.init) ?? .left
        showsTree = defaults.bool(forKey: Key.showsTree.rawValue)
        autoRefresh = defaults.object(forKey: Key.autoRefresh.rawValue) as? Bool ?? true
        refreshInterval = Self.seconds(defaults.object(forKey: Key.refreshInterval.rawValue) as? Double ?? 5)
        mediaDisplay = string(.mediaDisplay).flatMap(MediaDisplay.init) ?? .known
        hidesNG = defaults.bool(forKey: Key.hidesNG.rawValue)
        notifiesReplies = defaults.object(forKey: Key.notifiesReplies.rawValue) as? Bool ?? true
        shortcutOverrides = (defaults.dictionary(forKey: Key.shortcuts.rawValue) ?? [:]).compactMapValues { $0 as? String }
    }

    func reset() {
        Key.allCases.forEach { defaults.removeObject(forKey: $0.rawValue) }
        let initial = Preferences(defaults: defaults)
        appearance = initial.appearance
        fontName = initial.fontName
        fontSize = initial.fontSize
        lineSpacing = initial.lineSpacing
        accent = initial.accent
        compactRows = initial.compactRows
        threadSort = initial.threadSort
        threadAscending = initial.threadAscending
        threadListPosition = initial.threadListPosition
        showsTree = initial.showsTree
        autoRefresh = initial.autoRefresh
        refreshInterval = initial.refreshInterval
        mediaDisplay = initial.mediaDisplay
        hidesNG = initial.hidesNG
        notifiesReplies = initial.notifiesReplies
        shortcutOverrides = initial.shortcutOverrides
    }

    private static func clamped(_ size: Double) -> Double {
        min(max(size, fontSizes.lowerBound), fontSizes.upperBound)
    }

    private static func seconds(_ value: Double) -> Double {
        min(max(value.rounded(), refreshIntervals.lowerBound), refreshIntervals.upperBound)
    }

    private func save(_ value: Any?, _ key: Key) {
        defaults.set(value, forKey: key.rawValue)
    }
}
