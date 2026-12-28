import Foundation
import Testing
import ItamaeCore

private func menu(_ categories: String) -> Data { Data(#"{"menu_list":[\#(categories)]}"#.utf8) }
private func board(_ url: String, _ name: String = "板") -> String {
    #"{"board_name":"\#(name)","url":"\#(url)","category_name":"板の分類"}"#
}

@Test func 板一覧を読める() throws {
    let data = menu(#"{"category_name":"分類","category_content":[\#(board("https://a.5ch.io/test_1/", "作り物"))]}"#)
    #expect(try BoardMenuParser.parse(data) == [
        BoardCategory(name: "分類", boards: [Board(name: "作り物", host: "a.5ch.io", directory: "test_1")])
    ])
}

@Test func 対象外の板と空の分類は出さない() throws {
    let urls = ["https://example.com/x/", "https://evilbbspink.com/x/", "https://bbspink.com/x/",
                "https://a.bbspink.com.example.com/x/", "https://www.bbspink.com/", "https://5ch.works/x/", "https://evil5ch.io/x/",
                "https://menu.5ch.io/x/y/", "https://a.5ch.io/", "https://a.5ch.io/%2E%2E/",
                "https://evil.example%2F.5ch.io/x/"]
    let data = menu(#"{"category_name":"分類","category_content":[\#(urls.map { board($0) }.joined(separator: ","))]}"#)
    #expect(try BoardMenuParser.parse(data).isEmpty)
}

@Test func 分類名がなければ板のものを使い欠けた板は飛ばす() throws {
    let data = menu(#"{"category_content":[{"board_name":"URLなし"},{"url":"https://a.5ch.io/y/"},{"board_name":1,"url":2},\#(board("https://a.5ch.io/x/"))]}"#)
    let categories = try BoardMenuParser.parse(data)
    #expect(categories.map(\.name) == ["板の分類"])
    #expect(categories.first?.boards.map(\.directory) == ["x"])
}

@Test(arguments: ["<html></html>", #"{"other":[]}"#]) func 板一覧でなければ失敗する(text: String) {
    #expect(throws: (any Error).self) { try BoardMenuParser.parse(Data(text.utf8)) }
}

@Test func BBSPINKの板を出し案内ページは出さない() throws {
    let urls = ["https://mercury.bbspink.com/x/", "https://www.bbspink.com/"]
    let data = menu(#"{"category_name":"BBSPINK","category_content":[\#(urls.map { board($0) }.joined(separator: ","))]}"#)
    #expect(try BoardMenuParser.parse(data).flatMap(\.boards) == [Board(name: "板", host: "mercury.bbspink.com", directory: "x")])
}
