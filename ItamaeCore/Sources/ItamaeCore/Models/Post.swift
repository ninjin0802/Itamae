public struct Post: Hashable, Sendable {
    public let number: Int
    public let name, mail, date: String
    public let id: String?
    public let rawBody: String

    public init(number: Int, name: String, mail: String, date: String, id: String?, rawBody: String) {
        self.number = number
        self.name = name
        self.mail = mail
        self.date = date
        self.id = id
        self.rawBody = rawBody
    }
}

public struct ThreadLog: Sendable {
    public let title: String
    public let posts: [Post]

    public init(title: String, posts: [Post]) {
        self.title = title
        self.posts = posts
    }
}
