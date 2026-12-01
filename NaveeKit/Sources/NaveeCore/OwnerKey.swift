// The owner identity: six bytes the scooter treats as its owner. Derived from Volt's NewOwnerKey.java and
// OwnerIdentityParser.java, plus the findings in docs/validation/new-scooter-setup.md.
//
// What the six bytes are (from reading the official NAVEE 2.1.9 app):
//   - They are the NAVEE account's numeric user ID, as six big-endian bytes.
//   - The app forces the top byte to 0x88 when the ID would otherwise leave it zero — which every ordinary
//     account ID does. So a real owner identity almost always looks like 88 xx xx xx xx xx.
//   - The owner check (0x30) carries only {key selector, role, identity}. No account token, no server proof.
//   - An unowned scooter (never bound, or released) adopts the identity in the first owner check it accepts.
//
// Those two facts are why Android-free setup is possible: see OwnerKeyExtraction below.

public struct OwnerKey: Equatable {
    /// Twelve upper-case hex digits.
    public let hex: String
    /// 0 = owner, 1 = shared user.
    public let role: Int

    public var bytes: [UInt8] { Hex.decode(hex)! }

    public init?(hex: String, role: Int = 0) {
        guard let bytes = Hex.decode(hex), bytes.count == 6, role == 0 || role == 1 else { return nil }
        self.hex = Hex.encode(bytes).uppercased()
        self.role = role
    }

    public init(bytes: [UInt8], role: Int = 0) {
        precondition(bytes.count == 6 && (role == 0 || role == 1))
        self.hex = Hex.encode(bytes).uppercased()
        self.role = role
    }

    /// The marker the app stamps on every ordinary account's key.
    public static let marker: UInt8 = 0x88

    /// A fresh owner key for a scooter with no owner: the 0x88 marker and five random bytes, so it has the
    /// shape of a real account identity and cannot be guessed. Caller supplies the randomness (SecureRandom /
    /// SystemRandomNumberGenerator on the device).
    public static func generate<R: RandomNumberGenerator>(using rng: inout R) -> OwnerKey {
        var bytes = [marker]
        for _ in 0..<5 { bytes.append(UInt8.random(in: 0...255, using: &rng)) }
        return OwnerKey(bytes: bytes, role: 0)
    }

    public static func generate() -> OwnerKey {
        var rng = SystemRandomNumberGenerator()
        return generate(using: &rng)
    }

    /// Derive the owner identity from a NAVEE account's numeric user ID, the same way the app does:
    /// six big-endian bytes, with the top byte set to 0x88 when it would be zero.
    public static func fromUserID(_ userID: UInt64) -> OwnerKey? {
        guard userID <= 0xFFFF_FFFF_FFFF else { return nil }  // must fit in 6 bytes
        var bytes = [UInt8](repeating: 0, count: 6)
        for i in 0..<6 { bytes[5 - i] = UInt8((userID >> (8 * i)) & 0xFF) }
        if bytes[0] == 0 { bytes[0] = marker }
        return OwnerKey(bytes: bytes, role: 0)
    }
}

/// Pulling an existing owner identity out of material captured without Android.
///
/// Two sources, in order of reliability:
///  1. A saved setup file / backup text (`identity: "88xxxxxxxxxx"`), e.g. from a one-time Android capture
///     you did on a borrowed phone — handled by `parse`.
///  2. The raw 0x30 owner-check frame the official app sends over Bluetooth, captured with a BLE sniffer
///     while the *official iOS app* connects to your scooter — handled by `fromAuthFrame`. This is the route
///     that needs no Android at all.
public enum OwnerKeyExtraction {
    /// Reads an owner identity from setup/backup text. Accepts a bare 12-hex string, or `identity: "…"` /
    /// `owner_identity: …` with an optional `role: 0|1`.
    public static func parse(_ text: String) -> OwnerKey? {
        let trimmed = text.trimmingCharactersInBasic()
        if trimmed.count == 12, let key = OwnerKey(hex: trimmed) { return key }

        var identity: String?
        var role = 0
        for rawLine in trimmed.split(whereSeparator: { $0 == "\n" || $0 == "\r" || $0 == "," || $0 == "{" || $0 == "}" }) {
            let line = String(rawLine)
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].lowercased().filter { $0.isLetter || $0 == "_" }
            let value = String(line[line.index(after: colon)...]).trimmingCharactersInBasic().filter { $0 != "\"" }
            if name.contains("identity"), value.count >= 12 {
                let candidate = String(value.prefix(12))
                if OwnerKey(hex: candidate) != nil { identity = candidate }
            } else if name == "role", let r = Int(value.prefix(1)), r == 0 || r == 1 {
                role = r
            }
        }
        guard let id = identity else { return nil }
        return OwnerKey(hex: id, role: role)
    }

    /// Reads the owner identity out of a captured 0x30 owner-check frame (the bytes the phone wrote to the
    /// scooter's write characteristic). Works on either a full wire frame (55 AA … FE FD) or the bare
    /// 9-byte auth payload {selector, role, id0..id5, trailer}.
    public static func fromAuthFrame(_ bytes: [UInt8]) -> OwnerKey? {
        var payload = bytes
        // Full frame: strip 55 AA flag cmd len … checksum FE FD.
        if bytes.count >= 9, bytes[0] == 0x55, bytes[1] == 0xAA, bytes[3] == Command.auth {
            let len = Int(bytes[4])
            guard bytes.count == len + 8 else { return nil }
            payload = Array(bytes[5..<(5 + len)])
        }
        guard payload.count == 9, payload[1] <= 1 else { return nil }
        let identity = Array(payload[2..<8])
        return OwnerKey(bytes: identity, role: Int(payload[1]))
    }
}

extension String {
    /// Trim without importing Foundation's CharacterSet.
    func trimmingCharactersInBasic() -> String {
        var s = Substring(self)
        while let f = s.first, f.isWhitespace || f == "\n" || f == "\r" { s = s.dropFirst() }
        while let l = s.last, l.isWhitespace || l == "\n" || l == "\r" { s = s.dropLast() }
        return String(s)
    }
}
