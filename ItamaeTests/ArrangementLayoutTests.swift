import AppKit
import ItamaeCore
import Testing
@testable import Itamae

private typealias Position = Preferences.ThreadListPosition

private extension Main {
    var window: NSWindow { controller.window! }
    var content: ContentSplitViewController {
        (window.contentViewController as! NSSplitViewController).splitViewItems[1].viewController as! ContentSplitViewController
    }
    var table: NSTableView { controller.threadList.table }
    var clip: NSClipView { table.enclosingScrollView!.contentView }

    func arrange(_ position: Position) async throws {
        preferences.threadListPosition = position
        try await wait { content.position == position }
        window.layoutIfNeeded()
    }

    /// ツールバーの下に隠れない最初の行
    var firstRow: Int { table.row(at: NSPoint(x: 1, y: clip.bounds.minY + clip.contentInsets.top + 1)) }

    var values: String {
        "clip=\(clip.bounds) inset=\(clip.contentInsets.top) table=\(table.frame) rows=\(table.rows(in: table.visibleRect)) view=\(controller.threadList.view.frame)"
    }
}

extension ToolbarTests {
    // 題名と×の広がりやすさが同じだと、×のほうが広がって真ん中に出る
    @Test(arguments: [CGFloat(1140), 600], [false, true])
    func タブの閉じるボタンは右端に小さく置く(width: CGFloat, gone: Bool) {
        for title in ["題", String(repeating: "長い題名", count: 30)] {
            // タブの列と同じく、幅を等分して並べる
            let items = [true, false].map { TabItem(title: title, isSelected: $0, isGone: gone) }
            let strip = NSStackView(views: items)
            strip.distribution = .fillEqually
            strip.spacing = 4
            strip.translatesAutoresizingMaskIntoConstraints = false
            let box = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 24))
            box.addSubview(strip)
            strip.widthAnchor.constraint(equalToConstant: width).isActive = true
            strip.leadingAnchor.constraint(equalTo: box.leadingAnchor).isActive = true
            box.layoutSubtreeIfNeeded()
            for item in items {
                let close = item.close.convert(item.close.bounds, to: item)
                #expect(close.width <= 24 && abs(item.bounds.width - 6 - close.maxX) < 3, "\(close) \(item.bounds.width)")
            }
        }
    }

    // 一度置いた後で列の幅が変わると起きる
    @Test func 並べ方を変えてもタブの閉じるボタンは右端に小さく置く() async throws {
        let m = Main(); defer { m.clean() }
        for (id, count) in [(viewA, 3), (viewB, 2)] {
            await m.transport.set(datURL(id), dat(count))
            await m.model.open(id, host: host, newTab: true)
        }
        try await m.wait { m.posts.tabBar.items.count == 2 }
        m.window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        m.window.orderBack(nil)
        defer { m.window.orderOut(nil) }
        for position in [Position.left, .top, .right, .left, .bottom] {
            try await m.arrange(position)
            try await Task.sleep(for: .milliseconds(100))
            m.window.layoutIfNeeded()
            for item in m.posts.tabBar.items {
                let close = item.close.convert(item.close.bounds, to: item)
                #expect(close.width <= 24 && abs(item.bounds.width - 6 - close.maxX) < 3,
                        "\(position) \(close) \(item.bounds.width)")
            }
        }
    }

    @Test func 低い窓で途中まで送った一覧は並べ方を往復しても行が出ている() async throws {
        let m = Main(); defer { m.clean() }
        let lines = (0..<60).map { "\(1_700_000_001 + $0).dat<>作り物のスレ その\($0) 長い題名の折り返しを確かめる (5)\n" }.joined()
        await m.transport.set("https://\(host)/soft/subject.txt", lines)
        await m.model.select(.board(Board(name: "板", host: host, directory: "soft")))
        try await m.wait { m.controller.threadList.rows.count == 60 }
        for start in [0, 30] {
            for position in [Position.top, .right, .bottom, .left] {
                try await m.arrange(.left)
                m.window.setContentSize(NSSize(width: 810, height: 300))
                m.window.layoutIfNeeded()
                m.table.scroll(NSPoint(x: 0, y: m.table.rect(ofRow: start).minY - m.clip.contentInsets.top))
                // 送った直後は行の高さが測り直されるので、落ち着いてから見る
                m.window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(100))
                m.window.layoutIfNeeded()
                let before = m.firstRow, was = m.values
                try await m.arrange(position)
                try await Task.sleep(for: .milliseconds(100))
                m.window.layoutIfNeeded()
                // 行の高さは幅で変わるので、前に先頭だった行がツールバーの下にまだ見えていることを確かめる
                let row = m.table.rect(ofRow: before), edge = m.clip.bounds.minY + m.clip.contentInsets.top
                #expect(before >= 0 && row.maxY > edge && row.minY < m.clip.bounds.maxY,
                        "\(start) \(position) \(before) \(row) \(m.values) was=\(was)")
            }
        }
    }

    @Test(arguments: [Preferences.ThreadListPosition.top, .bottom])
    func 低い窓を広げても画面の見える範囲からはみ出さない(position: Preferences.ThreadListPosition) async throws {
        let m = Main(); defer { m.clean() }
        let visible = try #require(NSScreen.main).visibleFrame
        // 出していないので、画面の下の端に置いても利用者には見えない
        for y in [visible.minY, visible.maxY - 340] {
            try await m.arrange(.left)
            m.window.setContentSize(NSSize(width: 900, height: 300))
            m.window.setFrameOrigin(NSPoint(x: visible.minX, y: y))
            try await m.arrange(position)
            let frame = m.window.frame
            #expect(frame.height >= 493 && frame.minY >= visible.minY && frame.maxY <= visible.maxY, "\(frame) \(visible)")
        }
    }
}
