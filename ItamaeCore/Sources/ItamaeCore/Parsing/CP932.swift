import Foundation

public enum CP932 {
    // windows-31j
    private static let encoding = String.Encoding(rawValue: 0x8000_0420)

    public static func decode(_ data: Data) -> String {
        // Foundation は1バイトでも壊れていると全体を nil にするので、そのときだけ1文字ずつ読む
        if let string = String(data: data, encoding: encoding) { return string }
        let bytes = [UInt8](data)
        var result = ""
        var i = 0
        while i < bytes.count {
            var length = 1
            switch bytes[i] {
            case 0x81...0x9F, 0xE0...0xFC:
                // 続きが ASCII などなら、区切り文字を飲み込まないよう先頭だけを捨てる
                if i + 1 < bytes.count {
                    switch bytes[i + 1] {
                    case 0x40...0x7E, 0x80...0xFF: length = 2
                    default: break
                    }
                }
                result += length == 2 ? String(bytes: bytes[i..<i + 2], encoding: encoding) ?? "\u{FFFD}" : "\u{FFFD}"
            default:
                result += String(bytes: [bytes[i]], encoding: encoding) ?? "\u{FFFD}"
            }
            i += length
        }
        return result
    }

    /// 送ると別の字になるもの（〜 など）を、相手に届く字にそろえる。CP932 にない字は `&#番号;` で届くのでそのまま
    static func delivered(_ string: String) -> String {
        string.unicodeScalars.map { scalar in
            String(scalar).data(using: encoding).map(decode) ?? String(scalar)
        }.joined()
    }

    public static func encode(_ string: String) -> Data {
        var result = Data()
        for scalar in string.unicodeScalars {
            result += String(scalar).data(using: encoding) ?? Data("&#\(scalar.value);".utf8)
        }
        return result
    }
}
