import Foundation

/// What the iPhone tells the Watch about the scooter. The phone owns the Bluetooth connection; the Watch only
/// shows this snapshot and sends `WatchCommand`s back. Encoded as JSON inside a WatchConnectivity dictionary.
struct WatchSnapshot: Codable, Equatable {
    enum Link: String, Codable { case none, connecting, ready, demo }

    var link: Link = .none
    var scooterName: String = "Scooter"
    var batteryPct: Int?
    var charging = false
    var range: String?            // "19 mi left"
    var locked: Bool?
    var speed: Double?            // in speedUnit
    var speedUnit: String = "mph"

    var recording = false
    var rideStartedAt: Date?
    var rideDistance: String?     // "2.4 mi"

    var navigating = false
    var navTurn: String?          // "Turn left onto E Randolph St"
    var navTurnDistance: String?  // "250 ft"
    var navArrival: String?       // "arrive 52%"

    var message: String?          // last status from the phone ("Unlocking…", "Stop the scooter first")
    var updatedAt = Date()

    var isConnected: Bool { link == .ready || link == .demo }

    static let key = "snapshot"

    func encoded() -> [String: Any] {
        guard let data = try? JSONEncoder().encode(self) else { return [:] }
        return [WatchSnapshot.key: data]
    }

    static func decode(_ dict: [String: Any]) -> WatchSnapshot? {
        guard let data = dict[key] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }
}

/// What the Watch asks the iPhone to do.
enum WatchCommand: String, Codable {
    case lock, unlock, startRide, finishRide, refresh

    static let key = "command"
    var message: [String: Any] { [WatchCommand.key: rawValue] }
    static func from(_ dict: [String: Any]) -> WatchCommand? {
        (dict[key] as? String).flatMap(WatchCommand.init(rawValue:))
    }
}
