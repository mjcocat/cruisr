// Unit conversion for display. The scooter stores and transmits speed in km/h and distance in km; the
// `display_units` setting (0x55) only flips a flag the scooter reports back as `metricUnits`. The app reads
// that flag and converts here, so switching to miles actually changes what the user sees.

public enum Units {
    public static let milesPerKm = 0.621371192

    /// Convert a km/h figure to the chosen unit's number.
    public static func speedValue(_ kmh: Double, metric: Bool) -> Double {
        metric ? kmh : kmh * milesPerKm
    }

    /// Convert a km figure to the chosen unit's number.
    public static func distanceValue(_ km: Double, metric: Bool) -> Double {
        metric ? km : km * milesPerKm
    }

    public static func speedUnit(_ metric: Bool) -> String { metric ? "km/h" : "mph" }
    public static func distanceUnit(_ metric: Bool) -> String { metric ? "km" : "mi" }

    /// A formatted speed string, already converted, e.g. "14 mph". Nil in -> nil out.
    public static func speed(_ kmh: Double?, metric: Bool, decimals: Int = 1) -> String? {
        guard let kmh else { return nil }
        return format(speedValue(kmh, metric: metric), decimals) + " " + speedUnit(metric)
    }

    /// A formatted distance string, already converted, e.g. "3.2 mi".
    public static func distance(_ km: Double?, metric: Bool, decimals: Int = 1) -> String? {
        guard let km else { return nil }
        return format(distanceValue(km, metric: metric), decimals) + " " + distanceUnit(metric)
    }

    /// A setting option labelled in km/h on the wire ("40 km/h") shown in the rider's units: with miles,
    /// "25 mph (40 km/h)", so the value the scooter gets is still visible. Any other label passes through.
    public static func speedOptionLabel(_ label: String, metric: Bool) -> String {
        guard !metric, label.hasSuffix(" km/h"), let kmh = Int(label.dropLast(5)) else { return label }
        return "\(Int(speedValue(Double(kmh), metric: false).rounded())) mph (\(kmh) km/h)"
    }

    private static func format(_ v: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", v == 0 ? 0.0 : v)
    }
}
