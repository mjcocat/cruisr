import Foundation

/// What iCloud sync stores, one CloudKit record each. The record name is the kind's prefix plus the item's own
/// id, so each item maps to exactly one record and a record can be traced back to its item.
public enum CloudItem: Hashable, Sendable {
    case ride(String)
    case charge(String)
    case reminder(UUID)
    case scooter(String)          // serial

    public enum Kind: String, CaseIterable, Sendable {
        case ride = "Ride", charge = "Charge", reminder = "Reminder", scooter = "Scooter"
        var prefix: String { rawValue.lowercased() + "." }
    }

    public var kind: Kind {
        switch self {
        case .ride: .ride
        case .charge: .charge
        case .reminder: .reminder
        case .scooter: .scooter
        }
    }

    /// The CloudKit record type.
    public var recordType: String { kind.rawValue }

    public var recordName: String {
        switch self {
        case .ride(let id), .charge(let id), .scooter(let id): kind.prefix + id
        case .reminder(let id): kind.prefix + id.uuidString
        }
    }

    public init?(recordName: String) {
        guard let kind = Kind.allCases.first(where: { recordName.hasPrefix($0.prefix) }) else { return nil }
        let id = String(recordName.dropFirst(kind.prefix.count))
        guard !id.isEmpty else { return nil }
        switch kind {
        case .ride: self = .ride(id)
        case .charge: self = .charge(id)
        case .scooter: self = .scooter(id)
        case .reminder:
            guard let u = UUID(uuidString: id) else { return nil }
            self = .reminder(u)
        }
    }
}

extension SavedScooter {
    /// The copy that goes to iCloud: no Bluetooth identifier or address, which only mean something on this phone.
    public var forCloud: SavedScooter {
        var s = self
        s.peripheralID = ""
        s.address = nil
        return s
    }

    /// Apply a scooter that arrived from iCloud. A scooter this phone already knows keeps its own Bluetooth
    /// identifier, address and shared flag (that follows the key on this phone) and takes the name and model;
    /// a new one is added with no identifier, so tapping it scans for it.
    public static func merging(_ incoming: SavedScooter, into list: [SavedScooter]) -> [SavedScooter] {
        var list = list
        if let i = list.firstIndex(where: { $0.serial == incoming.serial }) {
            list[i].name = incoming.name
            list[i].modelID = incoming.modelID
        } else {
            list.append(incoming.forCloud)
        }
        return list
    }

    /// Which serials a change to the saved list added or changed, and which it removed.
    public static func cloudChanges(from old: [SavedScooter], to new: [SavedScooter]) -> (saved: [String], removed: [String]) {
        let oldBy = Dictionary(old.map { ($0.serial, $0.forCloud) }, uniquingKeysWith: { a, _ in a })
        let saved = new.filter { oldBy[$0.serial] != $0.forCloud }.map(\.serial)
        let newSerials = Set(new.map(\.serial))
        let removed = old.map(\.serial).filter { !newSerials.contains($0) }
        return (saved, removed)
    }
}
