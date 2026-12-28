public enum HTMLText {
    public static func unescape(_ s: String) -> String {
        // 1回の走査で置き換えるので、&amp;lt; は &lt; で止まる
        s.replacing(/&(amp|lt|gt|quot|nbsp|#[0-9]+|#x[0-9A-Fa-f]+);/.matchingSemantics(.unicodeScalar)) { match in
            switch match.1 {
            case "amp": return "&"
            case "lt": return "<"
            case "gt": return ">"
            case "quot": return "\""
            case "nbsp": return "\u{A0}"
            default:
                let body = match.1.dropFirst()
                let value = body.first == "x" ? UInt32(body.dropFirst(), radix: 16) : UInt32(body)
                guard let scalar = value.flatMap(Unicode.Scalar.init) else { return String(match.0) }
                return String(scalar)
            }
        }
    }

    public static func plain(_ html: String) -> String {
        let lines = html.replacing(/<br\s*\/?>/.ignoresCase().matchingSemantics(.unicodeScalar), with: "\n")
        return unescape(lines.replacing(/<[^>]*>/.matchingSemantics(.unicodeScalar), with: ""))
    }
}
