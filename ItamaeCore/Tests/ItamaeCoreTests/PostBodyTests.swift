import Foundation
import Testing
import ItamaeCore

private func url(_ s: String) -> URL { URL(string: s)! }

@Test func アンカーと改行() {
    let expected: [PostSegment] = [.anchor(1...1, label: ">>1"), .text("\n乙")]
    #expect(PostBody.parse(#"<a href="../test/read.cgi/software/1/1">&gt;&gt;1</a> <br> 乙"#) == expected)
    // dat の本文は前後に空白が1つずつ付く
    #expect(PostBody.parse(" &gt;&gt;1 <br> 乙 ") == expected)
    #expect(PostBody.plainText("  一 <br> 二  ") == " 一\n二 ")
    #expect(PostBody.plainText(" ") == "")
}

@Test func 改行の前後の半角空白は1つずつだけ除く() {
    // AA の字下げは残す
    #expect(PostBody.plainText(" 一  <br>  　二 <br>  <br> ﾞ三 ") == "一 \n 　二\n\nﾞ三")
    #expect(PostBody.plainText("一<br>二<BR />三") == "一\n二\n三")
}

@Test func アンカーの範囲() {
    #expect(PostBody.parse("&gt;&gt;3-5ﾞ") == [.anchor(3...5, label: ">>3-5"), .text("ﾞ")])
    for text in ["&gt;&gt;5-3", "&gt;&gt;0", "&gt;&gt;0-3", "&gt;&gt;99999999999999999999", "&gt;&gt;1-99999999999999999999"] {
        #expect(PostBody.parse(text) == [.text(HTMLText.unescape(text))])
    }
}

@Test func URLを読む() {
    #expect(PostBody.parse("https://example.com/a?b=1&amp;c=2") ==
        [.link(url("https://example.com/a?b=1&c=2"), label: "https://example.com/a?b=1&c=2")])
    #expect(PostBody.parse("ttps://example.com") == [.link(url("https://example.com"), label: "ttps://example.com")])
    #expect(PostBody.parse("ttp://example.com") == [.link(url("http://example.com"), label: "ttp://example.com")])
}

@Test(arguments: ["。", "、", ")", "」", "。次の文", "）", ")。"])
func URLの後ろの記号は含めない(tail: String) {
    #expect(PostBody.parse("https://example.com/a" + tail) ==
        [.link(url("https://example.com/a"), label: "https://example.com/a"), .text(tail)])
}

@Test func 対になる括弧はURLに含める() {
    let wiki = "https://example.com/a_(b)"
    #expect(PostBody.parse("(\(wiki))") == [.text("("), .link(url(wiki), label: wiki), .text(")")])
}

@Test func スレへのリンク() {
    let link = ThreadLink(host: "egg.5ch.io", id: ThreadID(board: "software", key: "1768580567")!)
    for host in ["egg.5ch.io", "egg.5ch.net"] {
        let text = "https://\(host)/test/read.cgi/software/1768580567/l50"
        #expect(PostBody.parse(text) == [.thread(link, label: text)])
    }
    // %2F を含むホストは、戻すと別のサーバーを指す
    for text in ["https://evil5ch.io/test/read.cgi/software/1768580567/l50",
                 "https://evil.example%2F.5ch.io/test/read.cgi/software/1768580567/",
                 "https://egg.5ch.io/test/read.cgi/software/1/"] {
        #expect(PostBody.parse(text) == [.link(url(text), label: text)])
    }
}

@Test func 危ないものは文字にする() {
    #expect(PostBody.parse("<script>alert(1)</script>") == [.text("alert(1)")])
    for text in ["javascript:alert(1)", "file:///etc/passwd", "https://", "https://)"] {
        #expect(PostBody.parse(text) == [.text(text)])
    }
}

@Test(.timeLimit(.minutes(1))) func 長いURLでも遅くならない() {
    let text = "https://example.com/" + String(repeating: ")", count: 100_000)
    #expect(PostBody.parse(text).count == 2)
}

@Test func BBSPINKのスレへのリンク() {
    let link = ThreadLink(host: "mercury.bbspink.com", id: ThreadID(board: "board", key: "1768580567")!)
    let text = "https://mercury.bbspink.com/test/read.cgi/board/1768580567/l50"
    #expect(PostBody.parse(text) == [.thread(link, label: text)])
    for text in ["https://evilbbspink.com/test/read.cgi/board/1768580567/",
                 "https://bbspink.com.example.com/test/read.cgi/board/1768580567/"] {
        #expect(PostBody.parse(text) == [.link(url(text), label: text)])
    }
}

@Test(arguments: [
    ("本文", " 本文 "),
    ("1行目\n2行目\r\n3 行目", " 1行目 <br> 2行目 <br> 3行目 "),
    ("　全角　空白\t", " 全角空白 "),
    ("絵文字😀", " 絵文字&#128512; "),
    (">>1 <b> & \"", " <a href=\"../test/read.cgi/soft/1/1\">&gt;&gt;1</a> &lt;b&gt; &amp; &quot; "),
    ("https://example.com/x)", " https://example.com/x) "),
    // CP932 で往復すると別の字になるもの
    ("〜¥", " \(CP932.decode(CP932.encode("〜¥"))) "),
]) func 送った本文とレスの本文が同じ(message: String, raw: String) {
    #expect(PostBody.isSameText(message, raw))
}

@Test func 違う本文は同じにしない() {
    #expect(!PostBody.isSameText("本文", " 本文です "))
    #expect(!PostBody.isSameText("本文です", " 本文 "))
}

@Test func 題名は空白を除いて届く字で比べる() {
    #expect(PostBody.isSameTitle("新 しい〜😀<b>\n", "新しい\(HTMLText.unescape(CP932.decode(CP932.encode("〜"))))😀<b>"))
    #expect(!PostBody.isSameTitle("題", "題2"))
}
