import Foundation
import Testing
import ItamaeCore

private let url = URL(string: "https://egg.5ch.io/test/bbs.cgi")!
private let confirmForm = #"<form method=POST action="../test/bbs.cgi?guid=ON"><input type=hidden name=MESSAGE value="本文"><input type=submit name=submit value="承諾して書き込む"></form>"#

private func html(title: String = "", mark: String? = nil, body: String = "") -> String {
    let comment = mark.map { "<!-- 2ch_X:\($0) -->" } ?? ""
    return "<html><head><title>\(title)</title></head>\(comment)<body bgcolor=\"#fff\">\(body)</body></html>"
}

private func parse(_ html: String, status: Int = 200) -> PostOutcome {
    PostResponse.parse(CP932.encode(html), status: status, pageURL: url)
}

@Test(arguments: [
    html(title: "書きこみました。"), html(mark: "true"), html(title: "書きこみました。", mark: "true"),
]) func 成功(page: String) {
    #expect(parse(page) == .success(number: nil))
}

@Test(arguments: [html(title: "■ 書き込み確認 ■", body: "確認<br>\n" + confirmForm), html(mark: "cookie", body: "確認<br>\n" + confirmForm)])
func 確認画面は文と送り直すフォームを返す(page: String) {
    let form = PostForm(action: URL(string: "https://egg.5ch.io/test/bbs.cgi?guid=ON")!,
                        fields: [.init(name: "MESSAGE", value: "本文"), .init(name: "submit", value: "承諾して書き込む")])
    #expect(parse(page) == .confirm(message: "確認", form: form))
}

@Test func 確認画面なのにフォームが読めなければ失敗() {
    #expect(parse(html(title: "書き込み確認", body: "確認")) == .failure(message: "確認"))
}

@Test(arguments: [(html(title: "ＥＲＲＯＲ！", body: "<b>本文が長すぎます</b>"), 200), (html(mark: "error", body: "<b>本文が長すぎます</b>"), 200),
                  (html(body: "<b>本文が長すぎます</b>"), 403)])
func 失敗はタグを除いた文を返す(page: String, status: Int) {
    #expect(parse(page, status: status) == .failure(message: "本文が長すぎます"))
}

@Test func 文にはscriptとstyleとコメントを入れない() {
    let body = "<style>b{}</style><SCRIPT type=x>\nalert('書きこみました')\n</SCRIPT><!-- c -->A &amp; B<br>C"
    #expect(parse(html(mark: "error", body: body)) == .failure(message: "A & B\nC"))
}

@Test func 文が空なら決まった文にする() {
    #expect(parse("", status: 404) == .failure(message: "書き込めませんでした"))
    #expect(parse(html(mark: "error", body: " <br> ")) == .failure(message: "書き込めませんでした"))
}

@Test func 本文の言葉では成功にしない() {
    #expect(parse(html(title: "ＥＲＲＯＲ！", body: "書きこみました 2ch_X:true")) == .failure(message: "書きこみました 2ch_X:true"))
    #expect(parse(html(body: "書きこみました")) == .unknown)
    #expect(parse(html(body: #"<input value="<!-- 2ch_X:true -->">"#)) == .unknown)
    #expect(parse(html(body: "<script>'<!-- 2ch_X:true -->'</script>")) == .unknown)
}

@Test(arguments: [
    html(title: "書きこみました。", mark: "error"), html(title: "ＥＲＲＯＲ", mark: "true"),
    html(title: "書きこみました。", mark: "false"), html(title: "書きこみました。", mark: "cookie"),
    html(mark: "false"), html(mark: "check"), html(title: "何か"), "",
]) func 食い違いや分からない応答は不明(page: String) {
    #expect(parse(page) == .unknown)
}

@Test(arguments: [500, 503]) func サーバーの不調は不明(status: Int) {
    #expect(parse(html(title: "書きこみました。"), status: status) == .unknown)
    #expect(parse(html(title: "ＥＲＲＯＲ"), status: status) == .unknown)
}

@Test(arguments: [("123", 123), ("1", 1), ("0", nil), ("-1", nil), ("1.5", nil), ("abc", nil), ("", nil),
                  ("99999999999999999999", nil)] as [(String, Int?)])
func 成功の番号は正の整数だけを読む(header: String, number: Int?) {
    let data = CP932.encode(html(title: "書きこみました。"))
    #expect(PostResponse.parse(data, status: 200, pageURL: url, resnum: header) == .success(number: number))
}

@Test func 成功でなければ番号を読まない() {
    let data = CP932.encode(html(title: "ＥＲＲＯＲ！", body: "x"))
    #expect(PostResponse.parse(data, status: 200, pageURL: url, resnum: "5") == .failure(message: "x"))
}
