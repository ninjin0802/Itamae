import AppKit
import Testing
@testable import Itamae

@MainActor struct ReleasesMenuTests {
    @Test func 新しい版を確かめるはアプリのメニューから配布ページを開く() throws {
        let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
        let item = try #require(menu.item(withTitle: "新しい版を確かめる…"))
        #expect(menu.index(of: item) == menu.indexOfItem(withTitle: "いたまえについて") + 1 && item.keyEquivalent.isEmpty)

        let delegate = try #require(NSApp.delegate as? AppDelegate)
        let original = delegate.openURL
        defer { delegate.openURL = original }
        var opened: [URL] = []
        delegate.openURL = { opened.append($0) }
        NSApp.sendAction(try #require(item.action), to: delegate, from: item)
        #expect(opened.map(\.absoluteString) == ["https://github.com/ninjin0802/Itamae/releases"])
    }
}
