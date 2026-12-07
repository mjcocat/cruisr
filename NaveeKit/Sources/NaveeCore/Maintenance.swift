import Foundation

/// A maintenance check that comes due after a distance, a time, or whichever comes first. Distance counts on the
/// scooter's own odometer from when the reminder was set (or last marked done); time counts from that date.
public struct MaintenanceReminder: Codable, Equatable, Identifiable {
    public var id: UUID
    /// The scooter it belongs to (its serial).
    public var serial: String
    public var title: String
    public var everyKm: Double?
    public var everyDays: Int?
    /// Odometer when it was set or last done. nil = not read yet: distance starts counting at the next reading.
    public var sinceKm: Double?
    public var sinceDate: Date
    /// The distance-due notice already went out for this round (cleared when marked done).
    public var notifiedDistance: Bool

    public init(id: UUID = UUID(), serial: String, title: String, everyKm: Double?, everyDays: Int?,
                sinceKm: Double?, sinceDate: Date) {
        self.id = id
        self.serial = serial
        self.title = title
        self.everyKm = everyKm.flatMap { $0 > 0 ? $0 : nil }
        self.everyDays = everyDays.flatMap { $0 > 0 ? $0 : nil }
        self.sinceKm = sinceKm
        self.sinceDate = sinceDate
        notifiedDistance = false
    }

    public var isValid: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty && (everyKm != nil || everyDays != nil) }

    public struct Status: Equatable {
        /// Distance left before it's due (negative = overdue), when it counts distance and the odometer is known.
        public var kmLeft: Double?
        /// The date it comes due by time, when it counts time.
        public var dueDate: Date?
        public var isDue: Bool
    }

    public func status(odometerKm: Double?, now: Date, calendar: Calendar = .current) -> Status {
        var kmLeft: Double?
        if let every = everyKm, let since = sinceKm, let odo = odometerKm {
            kmLeft = every - max(0, odo - since)
        }
        let dueDate = everyDays.flatMap { calendar.date(byAdding: .day, value: $0, to: sinceDate) }
        let due = (kmLeft.map { $0 <= 0 } ?? false) || (dueDate.map { now.timeIntervalSince($0) >= 0 } ?? false)
        return Status(kmLeft: kmLeft, dueDate: dueDate, isDue: due)
    }

    /// Done: start the next round from now.
    public mutating func markDone(odometerKm: Double?, now: Date) {
        sinceKm = odometerKm ?? sinceKm
        sinceDate = now
        notifiedDistance = false
    }

    /// A reading arrived: start counting distance if it hadn't yet. Returns true if it changed.
    public mutating func adopt(odometerKm: Double) -> Bool {
        guard everyKm != nil, sinceKm == nil else { return false }
        sinceKm = odometerKm
        return true
    }

    /// Common checks to start from. Intervals are suggestions to edit, not manufacturer figures.
    public static let suggestions: [(title: String, everyKm: Double?, everyDays: Int?)] = [
        ("Check tire pressure", nil, 14),
        ("Inspect brakes", 300, 60),
        ("Check folding mechanism and screws", 500, 90),
        ("Check tire wear", 1000, 180),
        ("Clean and check lights", nil, 90),
    ]
}
