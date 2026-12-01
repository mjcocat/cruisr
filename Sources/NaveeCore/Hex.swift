public enum Hex {
    /// Lower-case hex, no separators.
    public static func encode<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        let digits = Array("0123456789abcdef")
        var out = ""
        for b in bytes {
            out.append(digits[Int(b >> 4)])
            out.append(digits[Int(b & 15)])
        }
        return out
    }

    /// Accepts upper or lower case, ignoring whitespace, colons and dashes. Nil on odd length or a non-hex digit.
    public static func decode(_ text: String) -> [UInt8]? {
        let cleaned = text.filter { !$0.isWhitespace && $0 != ":" && $0 != "-" }
        guard cleaned.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(cleaned.count / 2)
        var high: UInt8?
        for ch in cleaned {
            guard let v = ch.hexDigitValue else { return nil }
            if let h = high {
                out.append(h << 4 | UInt8(v))
                high = nil
            } else {
                high = UInt8(v)
            }
        }
        return out
    }
}
