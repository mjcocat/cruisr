import Foundation
import ActivityKit

/// What the Lock Screen / Dynamic Island Live Activity shows. Built into both the app (which starts and
/// updates it) and the widget extension (which draws it). Values arrive already formatted in the rider's units.
struct CruisrActivityAttributes: ActivityAttributes {
    enum Mode: String, Codable, Hashable { case riding, navigating, charging }

    struct ContentState: Codable, Hashable {
        var mode: Mode
        var batteryPct: Int?
        /// Speed in the rider's units, and that unit ("mph" / "km/h").
        var speed: Double?
        var speedUnit: String
        /// "14 mi" left on the battery (or to empty, when navigating).
        var range: String?
        /// Riding: distance so far. Navigating: the next turn. Charging: "to 100%".
        var detail: String?
        /// Navigating: distance to the next turn, e.g. "600 ft".
        var detailValue: String?
        /// Riding: when recording started (for a live timer). Charging: the estimated finish time.
        var timerStart: Date?
        var timerEnd: Date?
        var charging: Bool
    }

    var scooterName: String
}
