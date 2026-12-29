import AppKit
import CoreText

/// MS Pゴシックと同じ字幅の Monapo。Mac に登録せず、同梱のファイルから直接読む。
/// ファイルを差し替えればそのフォントになる（IPA フォントライセンスが求める置き換えの方法）
enum AsciiArtFont {
    static let license = Bundle.main.url(forResource: "IPA_Font_License_Agreement_v1.0", withExtension: "txt")!

    nonisolated(unsafe) private static let descriptor: CTFontDescriptor? = Bundle.main
        .url(forResource: "monapo", withExtension: "ttf")
        .flatMap { (CTFontManagerCreateFontDescriptorsFromURL($0 as CFURL) as? [CTFontDescriptor])?.first }

    static func font(size: CGFloat) -> NSFont? {
        descriptor.map { CTFontCreateWithFontDescriptor($0, size, nil) as NSFont }
    }
}
