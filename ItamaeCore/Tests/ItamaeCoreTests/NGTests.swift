import Testing
import ItamaeCore

private func post(_ number: Int, name: String = "名無しさん", id: String? = "abc", _ body: String = "本文") -> Post {
    Post(number: number, name: name, mail: "", date: "", id: id, rawBody: body)
}

@Test func IDと名前は完全に同じものだけに当てはまる() {
    let posts = [post(1, id: "abc"), post(2, id: "abcd"), post(3, id: nil),
                 post(4, name: "太郎 ◆trip", id: "x"), post(5, name: "太郎", id: "x")]
    #expect(NG.matches(posts, [NGEntry(.id, "abc")]) == [1: .id])
    #expect(NG.matches(posts, [NGEntry(.name, "太郎 ◆trip")]) == [4: .name])
}

@Test func 語句は本文に含めば英字の大小を区別せず当てはまる() {
    let posts = [post(1, " これは Spam です "), post(2, " a &lt; b <br> 次の行 "), post(3, " ＳＰＡＭ "), post(4, "ham")]
    #expect(NG.matches(posts, [NGEntry(.word, "sPAM")]) == [1: .word])
    // 表示される文字で比べる
    #expect(NG.matches(posts, [NGEntry(.word, "a < b\n次")]) == [2: .word])
    #expect(NG.matches(posts, [NGEntry(.word, "ｓｐａｍ")]) == [3: .word])
    #expect(NG.matches(posts, [NGEntry(.word, "br")]).isEmpty)
}

@Test func 空白だけの登録と自分のレスは隠さない() {
    let posts = [post(1, "a b"), post(2, "a b")]
    #expect(NG.matches(posts, [NGEntry(.word, " "), NGEntry(.word, "　\n"), NGEntry(.name, ""), NGEntry(.id, "")]).isEmpty)
    #expect(NG.matches(posts, [NGEntry(.word, "a")], mine: [1]) == [2: .word])
}

@Test func 複数に当てはまればID名前語句の順に理由を出す() {
    let entries = [NGEntry(.word, "本文"), NGEntry(.name, "名無しさん"), NGEntry(.id, "abc")]
    #expect(NG.matches([post(1), post(2, id: "z"), post(3, name: "別", id: "z")], entries) == [1: .id, 2: .name, 3: .word])
}

@Test func レス1000件と登録200件を調べられる() {
    let posts = (1...1000).map { post($0, id: "id\($0)", String(repeating: "長めの本文です。 <br> ", count: 10) + "番号\($0)番") }
    let entries = (1...200).map { NGEntry(.word, "番号\($0 * 5)番") }
    let clock = ContinuousClock()
    let start = clock.now
    #expect(NG.matches(posts, entries).count == 200)
    // 時間は機械によって違うので、判定せず報告に使う
    print("NG 1000x200: \(clock.now - start)")
}
