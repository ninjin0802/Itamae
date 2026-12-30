import AppKit

/// キー1つ。「⌃⌥⇧⌘」の順の記号と、⇧ を外した文字で持つ。この形のまま保存する
struct Shortcut: Hashable {
    private static let marks: [(NSEvent.ModifierFlags, Character)] = [
        (.function, "ƒ"), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
    ]

    let text: String
    var character: String { String(text.suffix(1)) }
    var modifiers: NSEvent.ModifierFlags {
        Self.marks.reduce(into: []) { flags, mark in if text.dropLast().contains(mark.1) { flags.insert(mark.0) } }
    }

    init(_ character: String, _ modifiers: NSEvent.ModifierFlags = []) {
        text = String(Self.marks.filter { modifiers.contains($0.0) }.map(\.1)) + character
    }

    init?(stored: String) {
        guard let last = stored.last else { return nil }
        self.init(String(last), Shortcut(raw: stored).modifiers)
        guard text == stored else { return nil }
    }

    private init(raw: String) { text = raw }

    /// `⇧` で文字が変わらないように、修飾キーを外した文字を取る
    init?(event: NSEvent) {
        guard let character = event.characters(byApplyingModifiers: []), character.count == 1,
              character.first?.isASCII == true else { return nil }
        self.init(character, event.modifierFlags.intersection([.control, .option, .shift, .command]))
    }

    init?(item: NSMenuItem) {
        var character = item.keyEquivalent
        guard !character.isEmpty else { return nil }
        var modifiers = item.keyEquivalentModifierMask
        if character != character.lowercased() { modifiers.insert(.shift) }
        // ⇧Tab の文字は、Tab ではなく BackTab になる
        if character == "\u{19}" { character = "\t"; modifiers.insert(.shift) }
        self.init(character.lowercased(), modifiers)
    }

    /// 文字の入力や Mac 標準の編集とぶつからない組だけを受ける
    var isAllowed: Bool {
        let printable = character.unicodeScalars.allSatisfy { (0x21...0x7e).contains($0.value) }
        if modifiers.contains(.command) { return printable || ["\t", "\r", " "].contains(character) }
        if modifiers.isEmpty { return printable }
        return isControlTab
    }

    var isControlTab: Bool { character == "\t" && (modifiers == .control || modifiers == [.control, .shift]) }

    var display: String {
        let name = switch character {
        case "\t": "Tab"
        case "\r": "Return"
        case " ": "Space"
        default: character.uppercased()
        }
        return text.dropLast() + name
    }

    /// このキーを使っている、変えられないもの。「⌘W は「閉じる」」の後ろに続く言葉を返す
    @MainActor func reservedUse(in menu: NSMenu?) -> String? {
        // アプリの切り替えとヘルプは macOS が先に取る
        if modifiers.contains(.command), [" ", "\t", "`"].contains(character) && (character != " " || modifiers == .command)
            || character == "/" && modifiers == [.shift, .command] { return "macOS" }
        for item in menu?.items ?? [] {
            if item.identifier.flatMap({ Command(rawValue: $0.rawValue) }) == nil, Shortcut(item: item) == self {
                return "「\(item.title)」"
            }
            if let found = reservedUse(in: item.submenu) { return found }
        }
        return nil
    }
}

/// キーを変えられる操作。名前は保存に使うので変えない。並びは設定画面の順
enum Command: String, CaseIterable {
    case compose, newThread, newTab, favorite
    case filterThreads, searchBoards, find, findNext, findPrevious, searchAll
    case toggleBoards, tree, autoRefresh, autoScroll, refresh
    case focusBoards, focusThreads, focusPosts, previousThread, nextThread, nextTab, previousTab
    case nextPost, previousPost, newPost, reply

    static let sections: [(String, [Command])] = [
        ("ファイル", [.compose, .newThread, .newTab, .favorite]),
        ("編集", [.filterThreads, .searchBoards, .find, .findNext, .findPrevious, .searchAll]),
        ("表示", [.toggleBoards, .tree, .autoRefresh, .autoScroll, .refresh]),
        ("移動", [.focusBoards, .focusThreads, .focusPosts, .previousThread, .nextThread, .nextTab, .previousTab,
                .nextPost, .previousPost, .newPost, .reply]),
    ]

    private var entry: (name: String, action: Selector, initial: Shortcut) {
        typealias C = MainWindowController
        return switch self {
        case .compose: ("書き込む", #selector(C.openCompose(_:)), .init("n", .command))
        case .newThread: ("新しいスレを立てる", #selector(C.openNewThread(_:)), .init("n", [.shift, .command]))
        case .newTab: ("新しいタブ", #selector(C.newTab(_:)), .init("t", .command))
        case .favorite: ("お気に入りに追加/外す", #selector(C.toggleFavorite(_:)), .init("d", .command))
        case .filterThreads: ("スレ名で絞り込む", #selector(C.searchThreads(_:)), .init("f", [.option, .command]))
        case .searchBoards: ("板を検索", #selector(C.searchBoards(_:)), .init("b", [.option, .command]))
        case .find: ("スレ内を検索", #selector(C.findInThread(_:)), .init("f", .command))
        case .findNext: ("次を検索", #selector(C.findNext(_:)), .init("g", .command))
        case .findPrevious: ("前を検索", #selector(C.findPrevious(_:)), .init("g", [.shift, .command]))
        case .searchAll: ("全板のスレタイ検索", #selector(C.searchAllThreads(_:)), .init("f", [.shift, .command]))
        case .toggleBoards: ("板一覧を隠す/表示", #selector(C.toggleBoards(_:)), .init("s", [.control, .command]))
        case .tree: ("ツリーで表示", #selector(C.toggleTree(_:)), .init("t", [.shift, .command]))
        case .autoRefresh: ("自動更新", #selector(C.toggleAutoRefresh(_:)), .init("r", [.shift, .command]))
        case .autoScroll: ("自動スクロール", #selector(C.toggleAutoScroll(_:)), .init("l", [.shift, .command]))
        case .refresh: ("更新", #selector(C.refresh(_:)), .init("r", .command))
        case .focusBoards: ("板一覧へ", #selector(C.focusBoards(_:)), .init("1", .command))
        case .focusThreads: ("スレ一覧へ", #selector(C.focusThreads(_:)), .init("2", .command))
        case .focusPosts: ("レスへ", #selector(C.focusPosts(_:)), .init("3", .command))
        case .previousThread: ("前のスレ", #selector(C.previousThread(_:)), .init("[", .command))
        case .nextThread: ("次のスレ", #selector(C.nextThread(_:)), .init("]", .command))
        case .nextTab: ("次のタブ", #selector(C.nextTab(_:)), .init("\t", .control))
        case .previousTab: ("前のタブ", #selector(C.previousTab(_:)), .init("\t", [.control, .shift]))
        case .nextPost: ("次のレス", #selector(C.nextPost(_:)), .init("j"))
        case .previousPost: ("前のレス", #selector(C.previousPost(_:)), .init("k"))
        case .newPost: ("最初の新着レス", #selector(C.jumpToNewPost(_:)), .init("n"))
        case .reply: ("選んだレスに返信", #selector(C.replyToSelectedPost(_:)), .init("r"))
        }
    }

    var name: String { entry.name }
    var action: Selector { entry.action }
    var initial: Shortcut { entry.initial }

    /// 単独のキーは入力欄より先にメニューが取るので、題名で見せて MainWindowController が受ける
    @MainActor private func show(_ shortcut: Shortcut?, in item: NSMenuItem) {
        let single = shortcut.flatMap { $0.modifiers.isEmpty ? $0 : nil }
        item.title = item.title.replacing(/（[^（）]*）$/, with: "") + (single.map { "（\($0.display)）" } ?? "")
        // 利用者が選んだキーは、キーボードの配列に合わせて置き換えさせない
        item.allowsAutomaticKeyEquivalentLocalization = shortcut == initial
        guard let shortcut, single == nil else {
            item.keyEquivalent = ""
            item.keyEquivalentModifierMask = .command
            return
        }
        var character = shortcut.character, modifiers = shortcut.modifiers
        // 英字の ⇧ は大文字で表す。⇧Tab の文字は BackTab
        if modifiers.contains(.shift), character != character.uppercased() {
            character = character.uppercased()
            modifiers.remove(.shift)
        } else if modifiers.contains(.shift), character == "\t" {
            character = "\u{19}"
        }
        item.keyEquivalent = character
        item.keyEquivalentModifierMask = modifiers
    }

    @MainActor static func apply(_ shortcuts: [Command: Shortcut], to menu: NSMenu) {
        for item in menu.items {
            item.identifier.flatMap { Command(rawValue: $0.rawValue) }.map { $0.show(shortcuts[$0], in: item) }
            item.submenu.map { apply(shortcuts, to: $0) }
        }
    }

    @MainActor func menuItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.identifier = NSUserInterfaceItemIdentifier(rawValue)
        show(initial, in: item)
        return item
    }
}

extension Preferences {
    /// 今の割り当て。ない操作は「なし」。読めない値と重なる値は初期のキーにする
    var shortcuts: [Command: Shortcut] {
        var result: [Command: Shortcut] = [:], changed: Set<Command> = [], used: Set<Shortcut> = []
        for command in Command.allCases {
            guard let stored = shortcutOverrides[command.rawValue] else { continue }
            if !stored.isEmpty {
                guard let shortcut = Shortcut(stored: stored), shortcut.isAllowed, !used.contains(shortcut),
                      shortcut.reservedUse(in: NSApp.mainMenu) == nil else { continue }
                result[command] = shortcut
                used.insert(shortcut)
            }
            changed.insert(command)
        }
        // 変えた値が、別の操作の初期のキーより先
        for command in Command.allCases where !changed.contains(command) && !used.contains(command.initial) {
            result[command] = command.initial
        }
        return result
    }

    /// nil は「なし」
    func setShortcut(_ shortcut: Shortcut?, for command: Command) {
        var keys = shortcuts
        keys[command] = shortcut
        shortcutOverrides = Command.allCases.reduce(into: [:]) { saved, command in
            if keys[command] != command.initial { saved[command.rawValue] = keys[command]?.text ?? "" }
        }
    }

    /// ツールチップなどに添える「（⌘N）」。なしならかっこごと出さない
    func hint(_ command: Command) -> String { shortcuts[command].map { "（\($0.display)）" } ?? "" }

    /// メニューの題名に添える、一文字のキー
    func suffix(_ command: Command) -> String { shortcuts[command]?.modifiers.isEmpty == true ? hint(command) : "" }
}
