import Foundation

public enum BoardMenuParser {
    public struct InvalidMenu: LocalizedError, Sendable {
        public init() {}
        public var errorDescription: String? { "板一覧の形式が正しくありません" }
    }

    public static func parse(_ data: Data) throws -> [BoardCategory] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let menu = root["menu_list"] as? [Any]
        else { throw InvalidMenu() }

        return menu.compactMap { item in
            guard let category = item as? [String: Any],
                  let content = category["category_content"] as? [Any]
            else { return nil }
            let entries = content.compactMap { $0 as? [String: Any] }
            let boards = entries.compactMap(board)
            guard !boards.isEmpty else { return nil }
            let name = category["category_name"] as? String
                ?? entries.lazy.compactMap { $0["category_name"] as? String }.first ?? ""
            return BoardCategory(name: name, boards: boards)
        }
    }

    private static func board(_ entry: [String: Any]) -> Board? {
        guard let name = entry["board_name"] as? String,
              let url = (entry["url"] as? String).flatMap(URL.init(string:)),
              // %2F などで別の宛先にならないよう、使える文字も確かめる
              let host = url.host(), host.wholeMatch(of: /[A-Za-z0-9.\-]+\.5ch\.io/) != nil,
              url.pathComponents.count == 2,
              url.pathComponents[1].wholeMatch(of: /[A-Za-z0-9_\-]+/) != nil
        else { return nil }
        return Board(name: name, host: host, directory: url.pathComponents[1])
    }
}
