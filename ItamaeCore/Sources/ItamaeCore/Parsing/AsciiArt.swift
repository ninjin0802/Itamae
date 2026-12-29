/// アスキーアートの見分け。間違いは利用者が右クリックで直せるので、ふつうの文を AA にしない側に寄せる
public enum AsciiArt {
    private static let strokes = Set("／＼＿￣｜|/\\_∧∨∩∪⊂⊃⌒彡＜＞<>^".unicodeScalars)

    public static func isArt(_ text: String) -> Bool {
        var lines = 0, art = 0
        for line in text.split(separator: "\n") where !line.allSatisfy(\.isWhitespace) {
            lines += 1
            if isArtLine(line) { art += 1 }
        }
        // 絵は1行では形にならない
        return art >= 3 && art * 2 >= lines
    }

    private static func isArtLine(_ line: Substring) -> Bool {
        // URL は線の文字が多い
        guard !line.contains("ttp") else { return false }
        var strokes = 0, visible = 0
        for scalar in line.unicodeScalars where !scalar.properties.isWhitespace {
            visible += 1
            // U+2500 からは罫線と塗りつぶし
            if Self.strokes.contains(scalar) || (0x2500...0x259F).contains(scalar.value) { strokes += 1 }
        }
        if strokes >= 3, strokes * 10 >= visible * 3 { return true }
        // 線が少なくても、空白で位置を合わせている行は絵の一部
        return strokes >= 2 && (line.prefix { $0.isWhitespace }.count >= 2
            || ["　　", " 　", "　 "].contains { line.contains($0) })
    }
}
