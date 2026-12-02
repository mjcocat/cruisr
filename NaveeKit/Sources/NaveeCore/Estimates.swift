// Small, pure estimation helpers for the UI. Deliberately simple and clearly labelled as estimates — the
// scooter does not report a charge-time, so this is a model, not a reading.

public enum Estimates {
    /// Rough minutes to reach the charge limit, from the current charge, the target, and the charge current.
    /// Uses a nominal pack capacity; returns nil when not charging or already at/above target.
    /// batteryAh defaults to the UT5 MAX-class ~13.5 Ah pack.
    public static func minutesToChargeLimit(percent: Int?, limit: Int?, amps: Double?, batteryAh: Double = 13.5) -> Int? {
        guard let percent, let amps, amps < -0.05 else { return nil }   // amps negative = charging
        let target = limit ?? 100
        guard target > percent else { return nil }
        let missingFraction = Double(target - percent) / 100.0
        let ahNeeded = missingFraction * batteryAh
        let hours = ahNeeded / abs(amps)
        let minutes = Int((hours * 60).rounded())
        return minutes > 0 ? minutes : nil
    }

    /// "1h 20m" / "45m" from a minute count.
    public static func humanDuration(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes)m" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h)h" : "\(h)h \(m)m"
    }

    /// A simple remaining-range estimate from charge and a per-model full-charge range (km).
    public static func rangeKm(percent: Int?, fullRangeKm: Double) -> Double? {
        guard let percent else { return nil }
        return Double(percent) / 100.0 * fullRangeKm
    }
}
