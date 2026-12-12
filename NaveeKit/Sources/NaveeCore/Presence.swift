import Foundation

/// "Who has the scooter?" for families sharing one. A scooter takes one phone at a time and stops advertising while
/// it's connected, so other phones can't ask it. Instead each phone posts a small note when it connects and
/// disconnects (and every few minutes while connected); the app stores it encrypted with a key derived from the
/// scooter's owner key, so only phones holding that key can read it (see PresenceService in the app).
public struct PresenceNote: Codable, Equatable {
    /// The name the person gave this phone in App settings ("Emma's iPhone"); empty when they haven't.
    public var phoneName: String
    /// A random ID for this install, so a phone recognises its own note.
    public var installID: String
    public var connected: Bool
    /// When it connected (connected) or disconnected (not connected).
    public var since: Date
    /// Last time the phone confirmed the state; a connected note without a recent heartbeat is out of date
    /// (the app was closed or the phone went away without saying so).
    public var heartbeat: Date
    /// Posted by the owner's phone (not a shared one).
    public var isOwner: Bool
    /// The owner's name for the scooter, so phones it's shared with can show the same name.
    public var scooterName: String?

    public init(phoneName: String, installID: String, connected: Bool, since: Date, heartbeat: Date, isOwner: Bool,
                scooterName: String?) {
        self.phoneName = phoneName
        self.installID = installID
        self.connected = connected
        self.since = since
        self.heartbeat = heartbeat
        self.isOwner = isOwner
        self.scooterName = scooterName
    }
}

public enum Presence {
    /// How often a connected phone confirms it's still connected.
    public static let heartbeatEvery: TimeInterval = 5 * 60
    /// A connected note older than this is no longer trusted as "connected now".
    public static let freshFor: TimeInterval = 12 * 60
    /// Older notes aren't worth showing at all.
    public static let showFor: TimeInterval = 24 * 3600

    public enum Status: Equatable {
        /// Another phone says it's connected, and confirmed it recently.
        case connected(PresenceNote)
        /// Another phone had it most recently (disconnected, or stopped confirming).
        case last(PresenceNote)
    }

    /// What to show about other phones, from all notes for one scooter. Notes from this install are ignored.
    public static func status(_ notes: [PresenceNote], me installID: String, now: Date) -> Status? {
        let others = notes.filter { $0.installID != installID && now.timeIntervalSince($0.heartbeat) < showFor }
        if let live = others.filter({ $0.connected && now.timeIntervalSince($0.heartbeat) < freshFor })
            .max(by: { $0.since < $1.since }) {
            return .connected(live)
        }
        guard let latest = others.max(by: { lastSeen($0) < lastSeen($1) }) else { return nil }
        return .last(latest)
    }

    /// When the phone last had the scooter: its disconnect time, or its last heartbeat if it never said.
    static func lastSeen(_ n: PresenceNote) -> Date { n.connected ? n.heartbeat : n.since }

    /// The owner's name for the scooter, from the owner's newest note that has one.
    public static func ownerScooterName(_ notes: [PresenceNote]) -> String? {
        notes.filter { $0.isOwner && !($0.scooterName ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
            .max(by: { $0.heartbeat < $1.heartbeat })?.scooterName
    }
}
