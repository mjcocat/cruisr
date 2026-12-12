// Which scooter may be offered the owner key.
//
// The owner check binds an unowned (new or reset) scooter to whatever key it is offered first, so the key must
// never go to a scooter by accident: not the first one a scan happens to find, and not a second scooter nearby.
// The rules, from Volt's iOS port (ios/README.md, "Whose key goes where"):
//   - A saved scooter is recognised before connecting by the address in its advertisement or by the
//     CoreBluetooth identifier saved for it, and only when exactly one saved scooter fits.
//   - After the owner check its serial must match the saved one (Session.expectedSerial), or nothing is sent.
//   - An unsaved scooter gets the key only when the person picked that one scooter and confirmed it.

public struct SavedScooter: Codable, Equatable, Identifiable {
    /// CoreBluetooth's identifier for this scooter on this phone (a UUID string). Not portable between devices.
    public var peripheralID: String
    /// 12 hex digits from the advertisement, when it carries one.
    public var address: String?
    /// The serial read after the owner check.
    public var serial: String
    public var modelID: Int
    public var name: String
    /// Added from someone else's share (ScooterShare): it has its own key, kept apart from this phone's owner key,
    /// and it can't be shared again.
    public var shared: Bool
    /// The person named it on this phone. A shared scooter otherwise follows the owner's name for it.
    public var customName: Bool = false

    public var id: String { serial }

    public init(peripheralID: String, address: String?, serial: String, modelID: Int, name: String, shared: Bool = false) {
        self.peripheralID = peripheralID
        self.address = address?.uppercased()
        self.serial = Session.normalizedSerial(serial)
        self.modelID = modelID
        self.name = name
        self.shared = shared
    }

    private enum CodingKeys: String, CodingKey { case peripheralID, address, serial, modelID, name, shared, customName }

    // Lists saved before sharing existed have no "shared" field.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        peripheralID = try c.decode(String.self, forKey: .peripheralID)
        address = try c.decodeIfPresent(String.self, forKey: .address)
        serial = try c.decode(String.self, forKey: .serial)
        modelID = try c.decode(Int.self, forKey: .modelID)
        name = try c.decode(String.self, forKey: .name)
        shared = try c.decodeIfPresent(Bool.self, forKey: .shared) ?? false
        customName = try c.decodeIfPresent(Bool.self, forKey: .customName) ?? false
    }
}

public enum KeyOffer: Equatable {
    /// A saved scooter: connect, and require its serial after the owner check.
    case saved(SavedScooter)
    /// Not saved: only after the person confirms this scooter, since an unowned one would adopt the key.
    case needsConfirmation
    /// Its address contradicts the saved scooter with this identifier, or it fits more than one: don't offer the key.
    case refused(String)
}

public enum KeyOfferPolicy {
    /// Decide whether a sighting may be offered the key. `address` is the advertised address (12 hex), if any.
    public static func decide(peripheralID: String, address: String?, saved: [SavedScooter]) -> KeyOffer {
        let addr = address?.uppercased()
        var matches: [SavedScooter] = []
        for s in saved {
            if let a = addr, let sa = s.address {
                if a == sa { matches.append(s) }          // the address decides when both are known
            } else if !s.peripheralID.isEmpty, s.peripheralID == peripheralID {   // "" = not known on this phone
                matches.append(s)
            }
        }
        // Same identifier, different address: something's off (a different scooter, or a reset phone mapping).
        if matches.isEmpty, let a = addr,
           saved.contains(where: { $0.peripheralID == peripheralID && $0.address != nil && $0.address != a }) {
            return .refused("This scooter's address doesn't match the one saved for it.")
        }
        if matches.count > 1 { return .refused("More than one saved scooter fits this one.") }
        if let m = matches.first { return .saved(m) }
        return .needsConfirmation
    }

    /// Add or update a scooter once its owner check passed and its serial was read. Matched by serial.
    public static func remember(_ scooter: SavedScooter, in saved: [SavedScooter]) -> [SavedScooter] {
        var scooter = scooter
        // Reconnecting never changes whether a scooter came from a share.
        if let old = saved.first(where: { $0.serial == scooter.serial }) { scooter.shared = old.shared }
        var out = saved.filter { $0.serial != scooter.serial }
        // A new identifier or address now belongs to this scooter alone.
        out = out.map { s in
            var s = s
            if s.peripheralID == scooter.peripheralID { s.peripheralID = "" }
            if let a = scooter.address, s.address == a { s.address = nil }
            return s
        }
        out.append(scooter)
        return out
    }
}
