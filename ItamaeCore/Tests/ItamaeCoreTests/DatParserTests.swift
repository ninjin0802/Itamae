import Foundation
import Testing
import ItamaeCore

private func parse(_ text: String) -> ThreadLog { DatParser.parse(CP932.encode(text)) }

@Test func datを読める() {
    let log = parse("名無し<>sage<>2026/01/17(土) 01:22:47.95 ID:AbCd0<> 本文 <br> 続き <>題 &amp; 名\n"
        + "名無し </b>◆trip<b><><>2026/01/17(土) 01:23:00.00 ID:Zz9 BE:1-2<> 二 <>\n")
    #expect(log.title == "題 & 名")
    #expect(log.posts == [
        Post(number: 1, name: "名無し", mail: "sage", date: "2026/01/17(土) 01:22:47.95", id: "AbCd0", rawBody: " 本文 <br> 続き "),
        Post(number: 2, name: "名無し ◆trip", mail: "", date: "2026/01/17(土) 01:23:00.00", id: "Zz9", rawBody: " 二 "),
    ])
}

@Test func IDがなければnil() {
    let post = parse("名無し<><>2026/01/17(土) 01:22:47.95<>本文<>題\n").posts.first
    #expect(post?.id == nil)
    #expect(post?.date == "2026/01/17(土) 01:22:47.95")
}

@Test func 壊れた行と空行も1レスに数える() {
    let log = parse("a<><>d<>一<>題\n壊れた<>行\n\nb<><>d<>四<>\n")
    #expect(log.posts.map(\.number) == [1, 2, 3, 4])
    #expect(log.posts.map(\.rawBody) == ["一", "壊れた<>行", "", "四"])
    #expect(log.title == "題")
    #expect(parse("").posts.isEmpty)
}

@Test func 文字参照を戻す() {
    #expect(HTMLText.unescape("&amp;&lt;&gt;&quot;&nbsp;&#9312;&#x2460;") == "&<>\"\u{A0}①①")
    #expect(HTMLText.unescape("&amp;lt;") == "&lt;")
    let invalid = "&#xD800; &#1114112; &#99999999999; &#; &unknown; & a"
    #expect(HTMLText.unescape(invalid) == invalid)
}

@Test func 本文を平文にする() {
    #expect(HTMLText.plain(#"一<br>二<BR />三 <a href="x">&gt;&gt;1</a>&lt;b&gt;"#) == "一\n二\n三 >>1<b>")
}

// ﾟ と ﾞ は直前の文字と結合するので、区切りを見落としやすい
@Test func 区切りの直後の半濁点() {
    let log = parse("ﾟ名<>ﾞ<>ﾟ日 ID:a<>ﾟ本文<>ﾟ題\n")
    #expect(log.title == "ﾟ題")
    #expect(log.posts == [Post(number: 1, name: "ﾟ名", mail: "ﾞ", date: "ﾟ日", id: "a", rawBody: "ﾟ本文")])
    #expect(HTMLText.plain("a<br>ﾟ<b>ﾞ&amp;ﾟ") == "a\nﾟﾞ&ﾟ")
}

@Test func メール欄の文字参照を戻す() {
    #expect(parse("名<>a&amp;b<>日<>本文<>題\n").posts.first?.mail == "a&b")
}
