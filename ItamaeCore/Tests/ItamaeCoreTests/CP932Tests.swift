import Foundation
import Testing
import ItamaeCore

@Test func 機種依存文字を読める() { #expect(CP932.decode(Data([0x87,0x40,0xFB,0xFC,0x81,0x60,0x82,0xA0])) == "①髙～あ") }
@Test func 壊れたバイトだけ置き換える() { #expect(CP932.decode(Data([0x82,0xA0,0x81,0xFF,0x82,0xA2])) == "あ\u{FFFD}い") }
@Test func 末尾で切れた2バイト文字() { #expect(CP932.decode(Data([0x41,0x82])) == "A\u{FFFD}") }
@Test func 半角カナ() { #expect(CP932.decode(Data([0xB1,0xB2])) == "ｱｲ") }
@Test func 往復できる() { #expect(CP932.decode(CP932.encode("名無しさん①～")) == "名無しさん①～") }
@Test func ない文字は文字参照にする() { #expect(CP932.encode("a😀b") == Data("a&#128512;b".utf8)) }
// dat の区切り <> を、壊れた先頭バイトが飲み込まないこと
@Test func 壊れた組に続くASCIIは残す() { #expect(CP932.decode(Data([0x82,0x3C,0x3E])) == "\u{FFFD}<>") }
