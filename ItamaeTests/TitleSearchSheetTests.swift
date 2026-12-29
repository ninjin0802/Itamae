import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private let page = "https://ff5ch.syoboi.jp/?q=mac&alt=rss"
/// 作り物。DatTransport は Shift_JIS で返すので、英数字だけにする
private let feed = """
<?xml version="1.0" encoding="UTF-8"?><rss version="2.0"><channel>
<item><title>first  (5)</title><guid isPermaLink="true">http://egg.5ch.io/test/read.cgi/soft/1700000001/</guid><category>soft</category></item>
<item><title>second  (7)</title><guid isPermaLink="true">http://egg.5ch.io/test/read.cgi/soft/1700000002/</guid><category>soft</category></item>
</channel></rss>
"""

extension ToolbarTests {
    private func shown(_ m: Main) throws -> TitleSearchSheet {
        m.controller.presentSearch = { _, _ in }
        let item = try #require(NSApp.mainMenu?.item(withTitle: "編集")?.submenu?.item(withTitle: "全板のスレタイ検索…"))
        #expect(item.keyEquivalent == "F" && m.controller.validateMenuItem(item))
        NSApp.sendAction(try #require(item.action), to: m.controller, from: item)
        return m.controller.titleSearch
    }

    private func enter(_ sheet: TitleSearchSheet, _ word: String) async {
        sheet.field.stringValue = word
        #expect(sheet.control(sheet.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:))))
        await sheet.task?.value
    }

    @Test func 全板の検索はReturnで送り選ぶとアプリ内で開く() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set(page, feed)
        await m.transport.set(datURL(viewB), dat(3))
        let sheet = try shown(m)
        sheet.field.stringValue = "mac"
        // 打っている間に送る入口を持たない
        #expect(sheet.field.action == nil)
        await sheet.task?.value
        #expect(await m.transport.requests.isEmpty)
        await enter(sheet, "mac")
        #expect(await m.transport.requests == [page])
        #expect(sheet.table.numberOfRows == 2 && sheet.status.stringValue == "2件" && sheet.browserButton.isHidden)
        let cells = (0..<3).map { (sheet.tableView(sheet.table, viewFor: sheet.table.tableColumns[$0], row: 1) as? NSTextField)?.stringValue }
        #expect(cells == ["second", "soft", "7"])
        sheet.table.selectRowIndexes([1], byExtendingSelection: false)
        sheet.openSelected()
        try await m.wait { m.model.thread?.id == viewB && m.posts.ranges.count == 3 }
    }

    @Test func 全板の検索の失敗は理由とブラウザで開くボタンを出し空の言葉は送らない() async throws {
        let m = Main(); defer { m.clean() }
        let sheet = try shown(m)
        var opened: [URL] = []
        sheet.openURL = { opened.append($0) }
        #expect(sheet.note.stringValue.contains("ff5ch.syoboi.jp") && sheet.browserButton.isHidden)
        await enter(sheet, "  ")
        #expect(await m.transport.requests.isEmpty)
        await enter(sheet, "mac")
        #expect(sheet.status.stringValue.hasPrefix("検索できませんでした") && !sheet.browserButton.isHidden)
        sheet.browserButton.performClick(nil)
        #expect(opened.map(\.absoluteString) == ["https://ff5ch.syoboi.jp/?q=mac"])
    }

    @Test func 全板の検索中のReturnは進行中の検索を取り消さない() async throws {
        let m = Main(); defer { m.clean() }
        await m.transport.set(page, feed)
        await m.transport.hold(page)
        let sheet = try shown(m)
        sheet.field.stringValue = "mac"
        func press() {
            _ = sheet.control(sheet.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.insertNewline(_:)))
        }
        press()
        await m.transport.waitFor(page)
        press()
        await m.transport.release(page)
        await sheet.task?.value
        #expect(sheet.table.numberOfRows == 2 && sheet.status.stringValue == "2件")
        // 終われば、また送れる
        await enter(sheet, "mac")
        #expect(sheet.status.stringValue == "2件")
    }

    @Test func 全板の検索の通信はCookieを持たない() {
        let configuration = TitleSearchSheet.configuration()
        #expect(configuration.httpCookieStorage == nil && !configuration.httpShouldSetCookies)
        #expect(configuration.urlCredentialStorage == nil && configuration.urlCache == nil)
    }

    @Test func スレ一覧の列のボタンから全板の検索を開く() throws {
        let m = Main(); defer { m.clean() }
        var presented = false
        m.controller.presentSearch = { presented = $1 is TitleSearchSheet }
        let item = try m.item("searchAll")
        NSApp.sendAction(try #require(item.action), to: item.target, from: item)
        #expect(presented)
    }
}
