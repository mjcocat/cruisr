import Foundation

// Formats Readings into labelled rows for the UI. Pure and testable; the SwiftUI layer just renders what
// this returns. Speed and distance follow the scooter's own units flag (`metricUnits`), defaulting to
// metric when it hasn't been read yet, so flipping Display units to miles changes these rows too.

public struct DisplayRow: Equatable {
    public let label: String
    public let value: String
    public init(_ label: String, _ value: String) { self.label = label; self.value = value }
}

public struct DisplaySection: Equatable {
    public let title: String
    public let rows: [DisplayRow]
    public init(_ title: String, _ rows: [DisplayRow]) { self.title = title; self.rows = rows }
}

public enum ReadingsDisplay {
    private static func f(_ v: Double?, _ decimals: Int, _ unit: String) -> String? {
        guard let v = v else { return nil }
        let s = String(format: "%.\(decimals)f", v == 0 ? 0.0 : v)
        return unit.isEmpty ? s : "\(s) \(unit)"
    }

    /// The headline rows for a home screen: battery, range, speed, lock, drive mode.
    /// `metric` overrides the scooter's units flag (the app has its own units preference).
    public static func headline(_ r: Readings, advertisedID: Int, metric: Bool? = nil) -> [DisplayRow] {
        let metric = metric ?? r.metricUnits ?? true
        var rows: [DisplayRow] = []
        if let b = r.batteryPercent { rows.append(DisplayRow("Battery", "\(b)%")) }
        if let range = Units.distance(r.remainingRangeKm, metric: metric, decimals: 0) { rows.append(DisplayRow("Range", range)) }
        if let s = Units.speed(r.speedKmh, metric: metric) { rows.append(DisplayRow("Speed", s)) }
        if let locked = r.locked { rows.append(DisplayRow("Lock", locked ? "Locked" : "Unlocked")) }
        if let mode = r.drivingModeRaw {
            rows.append(DisplayRow("Drive mode", DriveMode.label(productID: ModelCatalog.driveModeProduct(for: advertisedID), code: mode)))
        }
        return rows
    }

    /// Full read-only detail, grouped. Only rows the scooter actually reported appear.
    public static func sections(_ r: Readings, advertisedID: Int, metric: Bool? = nil) -> [DisplaySection] {
        let metric = metric ?? r.metricUnits ?? true
        var out: [DisplaySection] = []

        var battery: [DisplayRow] = []
        if let b = r.batteryPercent { battery.append(DisplayRow("Charge", "\(b)%")) }
        if let v = f(r.voltage, 2, "V") { battery.append(DisplayRow("Voltage", v)) }
        if let c = f(r.current, 2, "A") { battery.append(DisplayRow("Current", c)) }
        if let p = f(r.power, 0, "W") { battery.append(DisplayRow("Power", p)) }
        if let t = f(r.temperature, 0, "°C") { battery.append(DisplayRow("Temperature", t)) }
        if let h = r.batteryHealthPercent { battery.append(DisplayRow("Reported health", "\(h)%")) }
        if let cap = f(r.ratedCapacityAh, 2, "Ah") { battery.append(DisplayRow("Rated capacity", cap)) }
        if let cyc = r.chargeCycles { battery.append(DisplayRow("Charge count", "\(cyc)")) }
        if let lim = r.chargeLimitPercent { battery.append(DisplayRow("Charge limit", "\(lim)%")) }
        if !battery.isEmpty { out.append(DisplaySection("Battery", battery)) }

        var ride: [DisplayRow] = []
        if let s = Units.speed(r.speedKmh, metric: metric) { ride.append(DisplayRow("Speed", s)) }
        if let range = Units.distance(r.remainingRangeKm, metric: metric, decimals: 0) { ride.append(DisplayRow("Range", range)) }
        if let trip = Units.distance(r.tripKm, metric: metric) { ride.append(DisplayRow("Trip", trip)) }
        if let tm = r.tripMinutes { ride.append(DisplayRow("Trip time", "\(tm) min")) }
        if let mx = Units.speed(r.maxSpeedKmh, metric: metric) { ride.append(DisplayRow("Trip max", mx)) }
        if let av = Units.speed(r.avgSpeedKmh, metric: metric) { ride.append(DisplayRow("Trip avg", av)) }
        if let odo = Units.distance(r.odometerKm, metric: metric) { ride.append(DisplayRow("Odometer", odo)) }
        if let mode = r.drivingModeRaw {
            ride.append(DisplayRow("Drive mode", DriveMode.label(productID: ModelCatalog.driveModeProduct(for: advertisedID), code: mode)))
        }
        if !ride.isEmpty { out.append(DisplaySection("Ride", ride)) }

        var settings: [DisplayRow] = []
        if let locked = r.locked { settings.append(DisplayRow("Lock", locked ? "Locked" : "Unlocked")) }
        if let m = r.metricUnits { settings.append(DisplayRow("Units", m ? "Metric" : "Imperial")) }
        if let prox = r.proximityKeyRaw { settings.append(DisplayRow("Proximity unlock", prox == 1 ? "On" : (prox == 0 ? "Off" : "\(prox) (raw)"))) }
        if !settings.isEmpty { out.append(DisplaySection("Settings", settings)) }

        var device: [DisplayRow] = []
        if let s = r.serial { device.append(DisplayRow("Serial", s)) }
        if let m = r.meterVersion { device.append(DisplayRow("Meter firmware", m)) }
        if let c = r.controllerVersion { device.append(DisplayRow("Controller firmware", c)) }
        if let b = r.batteryVersion { device.append(DisplayRow("Battery firmware", b)) }
        if !device.isEmpty { out.append(DisplaySection("Device", device)) }

        return out
    }
}
