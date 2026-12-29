import Testing
@testable import ItamaeCore

/// どれもこのテストのための作り物
@Suite struct AsciiArtTests {
    static let art = [
        // 顔と体
        "　　　∧＿∧\n　　（　・ω・）\n　　／　　　＼\n　｜　｜　　｜\n　　＼＿＿＿／",
        // 罫線の表
        "┌───┬───┐\n│　あ　│　い　│\n├───┼───┤\n│　う　│　え　│\n└───┴───┘",
        // 半角の線だけ
        "  /\\_/\\\n ( o.o )\n  > ^ <\n /     \\\n/_______\\",
        // 前に一言ある
        "これ作った\n\n　　　／￣￣￣＼\n　　／　　　　　＼\n　｜　　　　　　　｜\n　　＼＿＿＿＿＿／",
        "　　　　彡⌒ミ\n　　　（´・ω・｀）\n　　　／　　　＼\n　　⊂＿＿）　（＿⊃",
    ]

    static let prose = [
        "今日はいい天気ですね。\n散歩に行ってきました。\nとても気持ちよかったです。",
        "　段落の字下げをした文です。\n　次の段落も同じように下げます。\n　三つ目も同じです。",
        "・りんご\n・みかん\n・ぶどう\n・もも",
        "- one\n- two\n- three\n* four",
        "https://example.com/a/b_c/d__e\nhttps://example.com/___/___\nhttp://example.org/|/\\/|\nttps://example.net/_/_/_/",
        "りんご　　　　100円\nみかん　　　　 80円\nぶどう　　　　300円\n　　合計　　　480円",
        "a  =  1\nbb =  2\nccc = 3\nif a  ==  bb:",
        ">>1\n乙\n>>2\nそれな\n（笑）\n(´・ω・｀)",
        "ｷﾀ━━━(ﾟ∀ﾟ)━━━!!",
        "１行だけの長い線\n＿＿＿＿＿＿＿＿",
        "あいうえお／かきくけこ\nさしすせそ｜たちつてと\nなにぬねの＼はひふへほ",
        "",
    ]

    @Test(arguments: art) func アスキーアートと見分ける(text: String) {
        #expect(AsciiArt.isArt(text))
    }

    @Test(arguments: prose) func ふつうの文は見分けない(text: String) {
        #expect(!AsciiArt.isArt(text))
    }
}
