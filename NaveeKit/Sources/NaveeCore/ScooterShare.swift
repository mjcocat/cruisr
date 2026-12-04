import Foundation

/// A scooter one person hands to another (family sharing). It carries the owner key, so whoever holds it can
/// do everything the owner can with that scooter. Cruisr keeps it to the one scooter it names (the serial must
/// match after the owner check, as for any saved scooter) and won't share it again from the receiving phone.
///
/// The invite is a `cruisr://share#…` link, shown as a QR code or sent as text. It is encoded, not encrypted:
/// treat it like a house key. It stops being accepted after `expires`, which bounds how long a forwarded or
/// leaked invite works in Cruisr, but the key inside it doesn't change.
public struct ScooterShare: Codable, Equatable {
    public static let currentVersion = 1
    public static let scheme = "cruisr"
    public static let host = "share"
    /// How long an invite is accepted.
    public static let defaultLifetime: TimeInterval = 24 * 60 * 60

    public var v: Int
    public var serial: String
    public var modelID: Int
    public var name: String
    public var address: String?
    /// Owner identity, 12 hex digits.
    public var key: String
    /// Unix seconds after which Cruisr refuses the invite.
    public var expires: TimeInterval

    public enum ParseError: Error, Equatable {
        case notAShare, unreadable, newerVersion, expired, badKey
        public var message: String {
            switch self {
            case .notAShare: return "That isn't a Cruisr scooter invite."
            case .unreadable: return "The invite is incomplete. Ask for a new one."
            case .newerVersion: return "This invite needs a newer version of Cruisr."
            case .expired: return "This invite has expired. Ask for a new one."
            case .badKey: return "The invite's key isn't valid."
            }
        }
    }

    /// An invite for a scooter this phone owns.
    public init(scooter: SavedScooter, key: OwnerKey, now: Date = Date(), lifetime: TimeInterval = defaultLifetime) {
        v = Self.currentVersion
        serial = scooter.serial
        modelID = scooter.modelID
        name = scooter.name
        address = scooter.address
        self.key = key.hex
        expires = (now.timeIntervalSince1970 + lifetime).rounded()
    }

    public var url: URL {
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        let data = (try? enc.encode(self)) ?? Data()
        // In the fragment, so it never reaches a server if the link is opened in a browser.
        return URL(string: "\(Self.scheme)://\(Self.host)#\(Self.base64url(data))")!
    }

    public var ownerKey: OwnerKey? { OwnerKey(hex: key) }

    /// The saved scooter it becomes on the receiving phone. Its CoreBluetooth identifier isn't portable, so
    /// it's found by its advertised address (or the person's scan) and confirmed by serial.
    public var savedScooter: SavedScooter {
        SavedScooter(peripheralID: "", address: address, serial: serial, modelID: modelID, name: name, shared: true)
    }

    /// Read an invite from a link, or from text containing one (pasted from a message).
    public static func parse(_ text: String, now: Date = Date()) throws -> ScooterShare {
        let prefix = "\(scheme)://\(host)#"
        guard let start = text.range(of: prefix, options: .caseInsensitive) else { throw ParseError.notAShare }
        let payload = text[start.upperBound...].prefix { !$0.isWhitespace && $0 != "\"" && $0 != ">" }
        guard let data = fromBase64url(String(payload)),
              let share = try? JSONDecoder().decode(ScooterShare.self, from: data) else { throw ParseError.unreadable }
        guard share.v <= currentVersion else { throw ParseError.newerVersion }
        guard share.ownerKey != nil else { throw ParseError.badKey }
        guard !Session.normalizedSerial(share.serial).isEmpty else { throw ParseError.unreadable }
        guard now.timeIntervalSince1970 <= share.expires else { throw ParseError.expired }
        return share
    }

    public static func parse(_ url: URL, now: Date = Date()) throws -> ScooterShare {
        try parse(url.absoluteString, now: now)
    }

    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    static func fromBase64url(_ s: String) -> Data? {
        var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        return Data(base64Encoded: b)
    }
}
