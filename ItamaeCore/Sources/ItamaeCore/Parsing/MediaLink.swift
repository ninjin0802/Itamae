import Foundation

/// レスの中に出せるリンク
public enum MediaLink: Hashable, Sendable {
    case image(URL)
    case video(URL)
    case youtube(id: String)

    public init?(_ url: URL) {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if parts.scheme?.lowercased() == "http" {
            parts.scheme = "https"
            if parts.port == 80 { parts.port = nil }
        }
        guard let url = parts.url, Self.allows(url), let host = url.host()?.lowercased() else { return nil }
        let path = url.path().split(separator: "/").map(String.init)

        var youtube: String?
        if host == "youtu.be" {
            youtube = path.count == 1 ? path[0] : nil
        } else if ["youtube.com", "www.youtube.com", "m.youtube.com"].contains(host) {
            if path == ["watch"] { youtube = parts.queryItems?.first { $0.name == "v" }?.value }
            if path.count == 2, path[0] == "shorts" { youtube = path[1] }
        }
        if let youtube {
            // ID はそのまま接続先の一部になるので、形を限る
            guard youtube.wholeMatch(of: /[A-Za-z0-9_\-]{11}/) != nil else { return nil }
            self = .youtube(id: youtube)
        } else if host == "pbs.twimg.com", path.first == "media", path.count > 1 {
            self = .image(url)
        } else if ["imgur.com", "www.imgur.com", "m.imgur.com"].contains(host), path.count == 1,
                  path[0].wholeMatch(of: /[A-Za-z0-9]{5,8}/) != nil, let direct = URL(string: "https://i.imgur.com/\(path[0]).jpg") {
            self = .image(direct)
        } else {
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg", "png", "gif", "webp", "heic": self = .image(url)
            case "mp4", "mov", "m4v", "m3u8": self = .video(url)
            default: return nil
            }
        }
    }

    /// 読みに行くアドレス。YouTube は見出しの画像
    public var url: URL {
        switch self {
        case .image(let url), .video(let url): url
        case .youtube(let id): URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")!
        }
    }

    /// 読んでよいアドレスか。外から来たリンクで、手元の網の機器へ接続させない
    public static func allows(_ url: URL) -> Bool {
        // 符号化されたままのホスト名で、英数字だけに限る。IPv6 と全角の数字はここで落ちる
        guard url.scheme?.lowercased() == "https", var host = url.host(percentEncoded: true)?.lowercased(),
              host.wholeMatch(of: /[a-z0-9_\-.]+/) != nil
        else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        // 点のない名前は手元の網の名前。最後が数字なら、短い形や10進も含めて IP アドレス
        guard labels.count > 1, let last = labels.last, !["", "local", "localhost", "lan", "internal"].contains(last),
              !host.hasSuffix(".home.arpa")
        else { return false }
        return last.wholeMatch(of: /[0-9]+|0x[0-9a-f]*/) == nil
    }

    public static func isKnown(_ url: URL) -> Bool {
        guard let host = url.host()?.lowercased() else { return false }
        return ["imgur.com", "twimg.com", "ytimg.com"].contains { host == $0 || host.hasSuffix(".\($0)") }
    }
}
