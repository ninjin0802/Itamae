import Foundation

public struct PostForm: Hashable, Sendable {
    public struct Field: Hashable, Sendable {
        public let name, value: String

        public init(name: String, value: String) {
            self.name = name
            self.value = value
        }
    }

    public let action: URL
    public let fields: [Field]

    public init(action: URL, fields: [Field]) {
        self.action = action
        self.fields = fields
    }

    /// 書き込みの送信先を持つフォームのうち、`accept` が選ぶ最初のものを読む。`inputs` は入力欄の名前
    public static func parse(_ data: Data, pageURL: URL,
                             where accept: (PostForm, _ inputs: Set<String>) -> Bool = { _, _ in true }) -> PostForm? {
        var action: URL?
        var fields: [Field] = []
        var inputs: Set<String> = []
        var hasSubmit = false
        func accepted() -> PostForm? {
            action.map { PostForm(action: $0, fields: fields) }.flatMap { accept($0, inputs) ? $0 : nil }
        }
        for match in CP932.decode(data).matches(of: htmlToken) {
            guard let name = match.3?.lowercased() else { continue }
            let closing = match.2 == "/"
            if name == "form" {
                if action != nil, closing {
                    if let form = accepted() { return form }
                    (action, fields, inputs, hasSubmit) = (nil, [], [], false)
                }
                if action == nil, !closing, let value = attributes(match.4 ?? "")["action"],
                   let url = URL(string: value, relativeTo: pageURL)?.absoluteURL, isPostAddress(url) {
                    action = url
                }
            } else if name == "input", action != nil {
                let input = attributes(match.4 ?? "")
                if let key = input["name"] { inputs.insert(key) }
                let type = input["type"]?.lowercased()
                guard type == "hidden" || type == "submit", let key = input["name"], input["disabled"] == nil else { continue }
                if type == "submit" {
                    // ブラウザが送るのは押したボタン1つだけ
                    if hasSubmit { continue }
                    hasSubmit = true
                }
                fields.append(Field(name: key, value: input["value"] ?? ""))
            }
        }
        return accepted()
    }

    func values(_ name: String) -> [String] { fields.filter { $0.name == name }.map(\.value) }

    static func isPostAddress(_ url: URL) -> Bool {
        url.scheme == "https" && isAllowedHost(url.host() ?? "") && url.path == "/test/bbs.cgi"
    }

    private static func attributes(_ text: Substring) -> [String: String] {
        let attribute = /([^\s"'=<>\/]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/.matchingSemantics(.unicodeScalar)
        var result: [String: String] = [:]
        for match in text.matches(of: attribute) {
            result[match.1.lowercased()] = HTMLText.unescape(String(match.2 ?? match.3 ?? match.4 ?? ""))
        }
        return result
    }

    /// CP932 の `application/x-www-form-urlencoded`。改行は CRLF にそろえる
    public func encoded() -> Data {
        Data(fields.map { Self.escape($0.name) + "=" + Self.escape($0.value) }.joined(separator: "&").utf8)
    }

    private static func escape(_ string: String) -> String {
        var result = ""
        var previous: UInt8 = 0
        // CP932 の2バイト目に CR と LF は現れないので、バイトのまま置き換えられる
        for byte in CP932.encode(string) {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"),
                 UInt8(ascii: "*"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"):
                result.append(Character(UnicodeScalar(byte)))
            case UInt8(ascii: " "): result += "+"
            case 0x0A where previous == 0x0D: break
            case 0x0A, 0x0D: result += "%0D%0A"
            default: result += (byte < 0x10 ? "%0" : "%") + String(byte, radix: 16, uppercase: true)
            }
            previous = byte
        }
        return result
    }
}
