import Foundation
import ItamaeCore

enum SidebarItem: Hashable {
    case saved
    case board(Board)
}

struct OpenThread {
    let id: ThreadID
    var host: String
    var title: String
    var posts: [Post]
    var firstUnread: Int?
    var isGone: Bool
    /// 最後に増えたレスが自動更新で届いた
    var isAutoUpdate = false
}

/// タブ1つ。解析したレスは持たず、見せているタブの中身は `AppModel.thread` にある
struct ThreadTab {
    let key = UUID()
    /// nil は、まだ何も開いていない空のタブ
    var id: ThreadID?
    var host, title: String
    /// 開いたスレの順と、今いる位置。保存しない
    var history: [(id: ThreadID, host: String)]
    var position = 0

    init(id: ThreadID, host: String, title: String = "") {
        self.id = id
        self.host = host
        self.title = title
        history = [(id, host)]
    }

    init() {
        host = ""
        title = "新しいタブ"
        history = []
    }
}

/// 読んでいた位置。画素ではなく、一番上のレスの番号とずれ
typealias ReadingPosition = (number: Int, gap: CGFloat)

enum PostingState: Equatable {
    case idle
    case sending
    case confirm(message: String, form: PostForm)
    case failed(String)
    case unknown
}
