import Foundation
import Testing
import ItamaeCore

private let page = URL(string: "https://egg.5ch.io/test/read.cgi/soft/1768580567/l1")!

private func parse(_ html: String, _ url: URL = page) -> PostForm? {
    PostForm.parse(CP932.encode(html), pageURL: url)
}

private func form(_ action: String, _ inner: String = #"<input type=hidden name=bbs value=soft>"#) -> String {
    #"<form method="POST" action="\#(action)">\#(inner)</form>"#
}

@Test func 書き込みのフォームだけを選んで隠し項目とボタンを順に集める() throws {
    let html = """
    <html><head><script>var s = '<form action="//evil.5ch.io/test/bbs.cgi">';</script></head><body>
    <form method="POST" action="https://uplift.5ch.io/login"><input type="hidden" name="token" value="x"><input type="password" name="pass"></form>
    <form method="GET" action="//egg.5ch.io/test/read.cgi"><input type="hidden" name="q" value="1"></form>
    <!-- <form action="//old.5ch.io/test/bbs.cgi"></form> -->
    <form method="POST" accept-charset="Shift_JIS" action="//egg.5ch.io/test/bbs.cgi">
    <input type="text" name="FROM" size="70"> <input name="mail" size="70"> <textarea rows="5" name="MESSAGE"></textarea>
    <input type="checkbox" name="check" value="1"><input type="hidden" value="名前なし">
    <!-- <input type="hidden" name="commented" value="1"> -->
    <input type="hidden" name="bbs" value="soft">
    <INPUT value='1768580567' name='key' TYPE='hidden'>
    <input name=time type=hidden value=1798490309 />
    <input type="submit" name="submit" value="書き込む">
    <input type="hidden" name="oekaki_thread1" value="">
    <input type="hidden" name="memo" value="a&amp;lt;b &gt; &quot;c&quot; > &#128512;">
    </form></body></html>
    """
    let parsed = try #require(parse(html))
    #expect(parsed.action.absoluteString == "https://egg.5ch.io/test/bbs.cgi")
    #expect(parsed.fields == [
        .init(name: "bbs", value: "soft"), .init(name: "key", value: "1768580567"),
        .init(name: "time", value: "1798490309"), .init(name: "submit", value: "書き込む"),
        .init(name: "oekaki_thread1", value: ""), .init(name: "memo", value: #"a&lt;b > "c" > 😀"#),
    ])
}

@Test func 相対の送信先はページのURLを基準に直す() throws {
    let url = URL(string: "https://egg.5ch.io/test/bbs.cgi")!
    #expect(parse(form("../test/bbs.cgi?guid=ON"), url)?.action.absoluteString == "https://egg.5ch.io/test/bbs.cgi?guid=ON")
}

@Test(arguments: [
    "//example.com/test/bbs.cgi", "//evil5ch.io/test/bbs.cgi", "//a.5ch.io.example.com/test/bbs.cgi",
    "http://egg.5ch.io/test/bbs.cgi", "//egg.5ch.io/other/bbs.cgi", "//egg.5ch.io/test/bbs.cgi.php",
    "//example.com/?u=//egg.5ch.io/test/bbs.cgi", "",
]) func 送ってはいけない宛先のフォームは読まない(action: String) {
    #expect(parse(form(action)) == nil)
}

@Test func 閉じていないタグがあっても止まらない() {
    let attributes = String(repeating: #" a="b""#, count: 200)
    #expect(parse("<form action=/test/bbs.cgi><input\(attributes)")?.fields == [])
    #expect(parse("<input\(attributes)") == nil)
}

@Test func CP932にしてから符号化する() {
    let form = PostForm(action: page, fields: [
        .init(name: "MESSAGE", value: "a b+&=\nあ😀\r\n-_.*~\r"),
        .init(name: "submit", value: "書き込む"),
    ])
    #expect(String(decoding: form.encoded(), as: UTF8.self)
        == "MESSAGE=a+b%2B%26%3D%0D%0A%82%A0%26%23128512%3B%0D%0A-_.*%7E%0D%0A"
        + "&submit=%8F%91%82%AB%8D%9E%82%DE")
}
