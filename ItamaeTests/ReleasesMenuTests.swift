import AppKit
import Testing
@testable import Itamae

@MainActor final class FakeUpdater: Updating {
    var canCheckForUpdates = true
    var automaticallyChecksForUpdates = true
    var sessionInProgress = false
    var checks = 0
    func checkForUpdates() { checks += 1 }
}

@MainActor struct ReleasesMenuTests {
    @Test func 新しい版を確かめるはアプリのメニューから更新を確かめる() throws {
        let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
        let item = try #require(menu.item(withTitle: "新しい版を確かめる…"))
        #expect(menu.index(of: item) == menu.indexOfItem(withTitle: "いたまえについて") + 1 && item.keyEquivalent.isEmpty)

        let delegate = try #require(NSApp.delegate as? AppDelegate)
        let original = delegate.updater
        defer { delegate.updater = original }
        let fake = FakeUpdater()
        delegate.updater = fake
        NSApp.sendAction(try #require(item.action), to: delegate, from: item)
        #expect(fake.checks == 1)
    }

    @Test func 確かめられない間はメニューが無効() throws {
        let menu = try #require(NSApp.mainMenu?.items.first?.submenu)
        let item = try #require(menu.item(withTitle: "新しい版を確かめる…"))
        let delegate = try #require(NSApp.delegate as? AppDelegate)
        let original = delegate.updater
        defer {
            delegate.updater = original
            menu.update()
        }
        let fake = FakeUpdater()
        delegate.updater = fake
        menu.update()
        #expect(item.isEnabled)
        fake.canCheckForUpdates = false
        menu.update()
        #expect(!item.isEnabled)
        delegate.updater = nil
        menu.update()
        #expect(!item.isEnabled)
        // ほかの項目は、この判定で無効にしない
        #expect(try #require(menu.item(withTitle: "いたまえについて")).isEnabled)
    }
}
