import AppKit
import ItamaeCore
import Testing
@testable import Itamae

@MainActor private func choose(_ popup: NSPopUpButton, _ title: String) {
    popup.selectItem(withTitle: title)
    #expect(popup.titleOfSelectedItem == title)
    popup.sendAction(popup.action, to: popup.target)
}

@MainActor private func settings(_ s: Screen, cookies: HTTPCookieStorage? = nil) -> SettingsWindowController {
    // 利用者の Cookie に触れないように、テストではメモリだけの置き場所を使う
    SettingsWindowController(model: s.model, preferences: s.preferences,
                             cookies: cookies ?? URLSessionConfiguration.ephemeral.httpCookieStorage!)
}

@MainActor struct SettingsTests {
    @Test func タブは表示と一覧とレスと通知とデータ() {
        let s = Screen(); defer { s.clean() }
        #expect(settings(s).tabs.tabViewItems.map(\.label) == ["表示", "一覧", "レス", "通知", "データ", "NG", "キー"])
    }

    @Test func 変更は保存され開き直しても残る() throws {
        let s = Screen(); defer { s.clean() }
        let c = settings(s)
        choose(c.appearance, "ダーク")
        choose(c.spacing, "広い")
        choose(c.accent, "緑")
        choose(c.rows, "詰める")
        choose(c.sort, "レス数順")
        choose(c.direction, "昇順（少ない順）")
        #expect(c.media.titleOfSelectedItem == "よく使われる場所だけ自動")
        choose(c.media, "自動で出さない")
        c.size.doubleValue = 18
        c.size.sendAction(c.size.action, to: c.size.target)
        c.font.selectItem(at: 1)
        c.font.sendAction(c.font.action, to: c.font.target)

        let saved = Preferences(defaults: UserDefaults(suiteName: s.suite)!)
        #expect(saved.appearance == .dark && saved.lineSpacing == .wide && saved.accent == "green")
        #expect(saved.compactRows && saved.threadSort == .count && saved.fontSize == 18)
        #expect(saved.threadAscending)
        #expect(saved.mediaDisplay == .none)
        let name = try #require(saved.fontName)
        #expect(NSFont(name: name, size: 15) != nil)

        let reopened = settings(s)
        #expect(reopened.appearance.titleOfSelectedItem == "ダーク")
        #expect(reopened.direction.titleOfSelectedItem == "昇順（少ない順）")
        #expect(reopened.accent.titleOfSelectedItem == "緑")
        #expect(reopened.media.titleOfSelectedItem == "自動で出さない")
        #expect(reopened.font.indexOfSelectedItem == 1)
        #expect(reopened.sizeLabel.stringValue == "18 pt")
    }

    @Test func 自動更新の間隔は初め5秒で範囲に収めて覚え戻すと5秒() {
        let s = Screen(); defer { s.clean() }
        let c = settings(s)
        #expect(s.preferences.refreshInterval == 5 && c.interval.doubleValue == 5 && c.intervalLabel.stringValue == "5 秒")
        #expect(c.interval.minValue == 1 && c.interval.maxValue == 10 && c.interval.allowsTickMarkValuesOnly)
        #expect(c.interval.accessibilityLabel() == "自動更新の間隔" && c.interval.accessibilityValueDescription() == "5 秒")
        c.interval.doubleValue = 2
        c.interval.sendAction(c.interval.action, to: c.interval.target)
        #expect(c.intervalLabel.stringValue == "2 秒" && c.interval.accessibilityValueDescription() == "2 秒")
        let defaults = UserDefaults(suiteName: s.suite)!
        #expect(Preferences(defaults: defaults).refreshInterval == 2)
        for (saved, shown) in [(0.0, 1.0), (99, 10)] {
            defaults.set(saved, forKey: "refreshInterval")
            #expect(Preferences(defaults: defaults).refreshInterval == shown)
        }
        s.preferences.reset()
        #expect(s.preferences.refreshInterval == 5)
    }

    @Test func ほかで変えた値が設定画面に出る() async throws {
        let s = Screen(); defer { s.clean() }
        let c = settings(s)
        s.preferences.threadSort = .number
        try await s.wait { c.sort.titleOfSelectedItem == "板の順" }
        #expect(c.direction.itemTitles == ["降順（板の上から）", "昇順（板の下から）"])
        #expect(c.direction.indexOfSelectedItem == 0)
        s.preferences.threadAscending = true
        try await s.wait { c.direction.titleOfSelectedItem == "昇順（板の下から）" }
    }

    @Test func 文字と色の変更は開いているレスにすぐ反映する() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(3) { $0 == 2 ? "&gt;&gt;1" : "本文" })
        try await s.open(viewA, count: 3)
        let c = settings(s)
        let storage = s.controller.text.textStorage!
        func attribute<T>(_ key: NSAttributedString.Key, of string: String) -> T? {
            storage.attribute(key, at: (storage.string as NSString).range(of: string).location, effectiveRange: nil) as? T
        }
        #expect(attribute(.foregroundColor, of: ">>1") == NSColor.controlAccentColor)

        choose(c.accent, "緑")
        try await s.wait { attribute(.foregroundColor, of: ">>1") == NSColor.systemGreen }
        #expect(s.controller.text.linkTextAttributes?[.foregroundColor] as? NSColor == .systemGreen)

        c.size.doubleValue = 22
        c.size.sendAction(c.size.action, to: c.size.target)
        try await s.wait { (attribute(.font, of: "本文") as NSFont?)?.pointSize == 22 }
    }

    @Test func 行の高さと色の変更はスレ一覧にすぐ反映する() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set("https://\(host)/soft/subject.txt", "1700000001.dat<>題 (5)\n")
        await s.transport.set(datURL(viewA), dat(2))
        let list = ThreadListViewController(model: s.model, preferences: s.preferences)
        list.loadViewIfNeeded()
        await s.model.open(viewA, host: host)
        await s.model.select(.board(Board(name: "b", host: host, directory: "soft")))
        func cell() -> ThreadCellView? {
            list.rows.isEmpty ? nil : list.tableView(list.table, viewFor: nil, row: 0) as? ThreadCellView
        }
        try await s.wait { cell()?.title.maximumNumberOfLines == 2 }
        let c = settings(s)
        choose(c.rows, "詰める")
        choose(c.accent, "赤")
        try await s.wait { cell()?.title.maximumNumberOfLines == 1 && cell()?.badge.textColor == .systemRed }
    }

    @Test func 外観はアプリ全体にすぐ反映する() async throws {
        let s = Screen(); defer { s.clean() }
        let before = NSApp.appearance
        let task = s.preferences.followAppearance()
        defer { task.cancel(); NSApp.appearance = before }
        let c = settings(s)
        choose(c.appearance, "ダーク")
        try await s.wait { NSApp.appearance?.name == .darkAqua }
        choose(c.appearance, "自動")
        try await s.wait { NSApp.appearance == nil }
    }

    @Test func 初期設定に戻してもお気に入りとログは消さない() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(2))
        try await s.open(viewA, count: 2)
        s.model.toggleFavorite(Board(name: "b", host: host, directory: "soft"))
        s.preferences.accent = "green"
        s.preferences.fontSize = 20
        s.preferences.mediaDisplay = .all
        let c = settings(s)
        #expect(c.media.titleOfSelectedItem == "すべて自動")
        c.reset.performClick(nil)
        #expect(s.preferences.accent == nil && s.preferences.fontSize == 15 && s.preferences.mediaDisplay == .known)
        try await s.wait { c.media.titleOfSelectedItem == "よく使われる場所だけ自動" }
        try await s.wait { c.accent.indexOfSelectedItem == 0 && c.sizeLabel.stringValue == "15 pt" }
        #expect(s.model.favorites.count == 1 && s.model.logBytes() > 0)
    }

    @Test func ログの削除は大きさを示して確認してから() async throws {
        let s = Screen(); defer { s.clean() }
        await s.transport.set(datURL(viewA), dat(2))
        try await s.open(viewA, count: 2)
        let c = settings(s)
        let size = SettingsWindowController.size(s.model.logBytes())
        #expect(c.logSize.stringValue == size && c.deleteLogs.isEnabled)

        var shown = ""
        var answer = false
        c.confirm = { shown = $0.informativeText; return answer }
        await c.removeLogs()
        #expect(shown.contains(size) && shown.contains("過去ログになったスレは取り直せません"))
        #expect(s.model.logBytes() > 0)

        answer = true
        await c.removeLogs()
        #expect(s.model.logBytes() == 0 && !c.deleteLogs.isEnabled)
    }

    @Test func 書き込み用のCookieを削除する() throws {
        let s = Screen(); defer { s.clean() }
        let cookies = URLSessionConfiguration.ephemeral.httpCookieStorage!
        cookies.setCookie(try #require(HTTPCookie(properties: [
            .domain: ".5ch.io", .path: "/", .name: "MonaTicket", .value: "x",
        ])))
        #expect(cookies.cookies?.count == 1)
        let c = settings(s, cookies: cookies)
        c.deleteCookies.performClick(nil)
        #expect(cookies.cookies?.isEmpty == true)
    }

    // ボタンは押さない。テストの本体では何もしないが、本物の保存場所を消す処理につながる
    @Test func データのタブの一番下に削除のボタンがある() throws {
        let s = Screen(); defer { s.clean() }
        let c = settings(s)
        let pane = try #require(c.tabs.tabViewItems.first { $0.label == "データ" }?.viewController?.view)
        let grid = try #require(pane.subviews.first as? NSGridView)
        #expect(grid.cell(for: c.uninstall)?.row.map { grid.index(of: $0) } == grid.numberOfRows - 1)
        #expect((grid.cell(atColumnIndex: 0, rowIndex: grid.numberOfRows - 2).contentView as? NSBox)?.boxType == .separator)
        #expect(c.uninstall.title == "いたまえを削除…" && c.uninstall.keyEquivalent.isEmpty)
        #expect(c.uninstall.action == #selector(AppDelegate.uninstall(_:)))
        #expect(NSApp.target(forAction: try #require(c.uninstall.action), to: c.uninstall.target, from: c.uninstall)
            is AppDelegate)
        // 長い知らせが出ても、タブの高さに収まる
        c.status.stringValue = "ログを削除できませんでした（ファイルを削除するためのアクセス権がないため、操作を完了できませんでした。）"
        pane.layoutSubtreeIfNeeded()
        let button = c.uninstall.convert(c.uninstall.bounds, to: pane)
        #expect(pane.bounds.contains(button) && pane.bounds.contains(grid.frame))
        #expect(button.width >= c.uninstall.intrinsicContentSize.width)
    }

    @Test func クレジットの文字列() throws {
        let c = CreditsWindowController()
        func strings(_ view: NSView) -> [String] {
            let own = (view as? NSTextField)?.stringValue ?? (view as? NSButton)?.title
            return (own.map { [$0] } ?? []) + view.subviews.flatMap(strings)
        }
        let all = strings(c.window!.contentView!).joined(separator: "\n")
        for text in [AppInfo.displayVersion, "いたまえ", "MIT License", "Copyright (c) 2026 ninjin"] {
            #expect(all.contains(text), "\(text)")
        }
        // 利用者の決定で、5ch と PINKちゃんねる の断り書きとリンクは出さない
        for text in ["5ちゃんねる", "PINK", "bbspink"] {
            #expect(!all.contains(text), "\(text)")
        }

        // どの行も、窓の左右の端に接しない
        let stack = try #require(c.window!.contentView as? NSStackView)
        stack.layoutSubtreeIfNeeded()
        for view in stack.arrangedSubviews {
            let frame = view.alignmentRect(forFrame: view.frame)
            #expect(frame.minX >= 20 && frame.maxX <= stack.bounds.width - 20, "\(view)")
        }

        var opened: [String] = []
        c.openURL = { opened.append($0.absoluteString) }
        c.source.performClick(nil)
        c.issues.performClick(nil)
        #expect(opened == ["https://github.com/ninjin0802/Itamae", "https://github.com/ninjin0802/Itamae/issues"])
    }
}

@MainActor struct IconTests {
    @Test func アプリアイコンが組み込まれている() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CFBundleIconName") as? String == "AppIcon")
    }
}
