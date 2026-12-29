import Foundation
import Testing
@testable import ItamaeCore

private func link(_ string: String) -> MediaLink? { MediaLink(URL(string: string)!) }
private func image(_ string: String) -> MediaLink { .image(URL(string: string)!) }
private func video(_ string: String) -> MediaLink { .video(URL(string: string)!) }

struct MediaLinkTests {
    @Test(arguments: ["jpg", "jpeg", "png", "gif", "webp", "heic", "JPG", "Png"])
    func 画像の拡張子(_ ext: String) {
        #expect(link("https://example.com/a.\(ext)") == image("https://example.com/a.\(ext)"))
        #expect(link("https://example.com/a.\(ext)?w=1") == image("https://example.com/a.\(ext)?w=1"))
    }

    @Test(arguments: ["mp4", "mov", "m4v", "m3u8", "MP4"])
    func 動画の拡張子(_ ext: String) {
        #expect(link("https://example.com/a.\(ext)?t=1") == video("https://example.com/a.\(ext)?t=1"))
    }

    @Test func twimgとimgur() {
        for url in ["https://pbs.twimg.com/media/Abc.jpg:large", "https://pbs.twimg.com/media/Abc?format=jpg&name=orig"] {
            #expect(link(url) == image(url))
        }
        for url in ["https://imgur.com/AbC1234", "http://www.imgur.com/AbC1234", "https://m.imgur.com/AbC1234"] {
            #expect(link(url) == image("https://i.imgur.com/AbC1234.jpg"))
        }
        #expect(link("https://i.imgur.com/AbC1234.png") == image("https://i.imgur.com/AbC1234.png"))
        for url in ["https://imgur.com/", "https://imgur.com/a/AbC1234", "https://pbs.twimg.com/profile/x",
                    "https://example.com/a.jpg:large", "https://i.imgur.com/AbC1234.gifv"] {
            #expect(link(url) == nil, "\(url)")
        }
    }

    @Test(arguments: ["https://www.youtube.com/watch?v=abcDEF_-123", "https://youtube.com/watch?t=3&v=abcDEF_-123",
                      "https://m.youtube.com/shorts/abcDEF_-123", "https://youtu.be/abcDEF_-123?si=x",
                      "http://youtu.be/abcDEF_-123"])
    func youtube(_ url: String) {
        #expect(link(url) == .youtube(id: "abcDEF_-123"))
    }

    @Test(arguments: ["https://www.youtube.com/watch?v=short", "https://www.youtube.com/watch?v=abcDEF_-123%22x",
                      "https://youtu.be/", "https://www.youtube.com/channel/abcDEF_-123",
                      "https://youtube.com.example.com/watch?v=abcDEF_-123", "https://x.com/a/status/1",
                      "https://example.com/", "ftp://example.com/a.jpg", "file:///a.jpg"])
    func そのほかはリンクだけ(_ url: String) {
        #expect(link(url) == nil)
    }

    @Test func httpはhttpsで読む() {
        #expect(link("http://example.com/a.jpg") == image("https://example.com/a.jpg"))
        #expect(link("http://example.com:80/a.jpg") == image("https://example.com/a.jpg"))
        #expect(link("HTTPS://Example.COM/a.jpg") != nil)
        #expect(link("https://example.com:8443/a.jpg") == image("https://example.com:8443/a.jpg"))
    }

    @Test(arguments: ["127.0.0.1", "192.168.1.1", "192.168.1.1:8080", "10.0.0.1.", "2130706433", "0x7f000001", "127.1",
                      "0177.0.0.1", "[::1]", "[::ffff:192.168.0.1]", "[fe80::1]:8080", "localhost", "LOCALHOST",
                      "localhost.", "localhost:3000", "printer.local", "Printer.LOCAL.", "a.localhost", "router",
                      "nas.lan", "db.Internal.", "tv.home.arpa",
                      "%31%32%37.0.0.1", "１２７.0.0.1"])
    func 内側の宛先は読まない(_ host: String) throws {
        for scheme in ["http", "https"] {
            if let url = URL(string: "\(scheme)://\(host)/a.jpg") {
                #expect(MediaLink(url) == nil, "\(url)")
                #expect(!MediaLink.allows(url), "\(url)")
            }
        }
    }

    @Test func 転送先の確かめ() {
        #expect(MediaLink.allows(URL(string: "https://example.com/x")!))
        #expect(!MediaLink.allows(URL(string: "http://example.com/x")!))
    }

    @Test func よく使われる置き場所() {
        for url in ["https://imgur.com/a", "https://i.imgur.com/a", "https://PBS.twimg.com/a", "https://i.ytimg.com/a"] {
            #expect(MediaLink.isKnown(URL(string: url)!), "\(url)")
        }
        for url in ["https://evilimgur.com/a", "https://imgur.com.example.com/a", "https://imgur.co/a",
                    "https://example.com/imgur.com"] {
            #expect(!MediaLink.isKnown(URL(string: url)!), "\(url)")
        }
    }

    @Test func 読むアドレス() {
        #expect(link("https://youtu.be/abcDEF_-123")?.url.absoluteString == "https://i.ytimg.com/vi/abcDEF_-123/hqdefault.jpg")
        #expect(link("https://example.com/a.mp4")?.url.absoluteString == "https://example.com/a.mp4")
    }
}
