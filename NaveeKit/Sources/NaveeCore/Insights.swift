// Cruisr Intelligence: turns recorded rides, charges and maintenance reminders into plain-language insights,
// battery-health estimates and personal records. Everything here runs on the phone from data the app already
// keeps; nothing is sent anywhere. Pure Swift, so every rule is unit-tested off-device.
//
// The rules are deliberately cautious: each insight needs a minimum amount of data before it says anything,
// and anything it can't support yet shows up in `learning` as what it's waiting for, instead of a guess.

import Foundation

// MARK: - Per-ride statistics

/// Distance and energy spent at one speed (1 km/h wide) in one drive mode. Energy counts only stretches with
/// power readings, so `whKm` (the distance those stretches covered) is kept apart from `km`.
public struct SpeedBin: Codable, Equatable {
    /// Speed band, km/h: [kmh, kmh + 1).
    public var kmh: Int
    /// Raw drive-mode code (nil when the scooter didn't report one).
    public var mode: Int?
    public var km: Double
    /// Distance with power readings, and the net energy used over it (regen subtracted).
    public var whKm: Double
    public var wh: Double

    public init(kmh: Int, mode: Int?, km: Double, whKm: Double, wh: Double) {
        self.kmh = kmh; self.mode = mode; self.km = km; self.whKm = whKm; self.wh = wh
    }
}

/// What Intelligence needs to know about one ride, small enough to keep in the ride list's index.
public struct RideStats: Codable, Equatable {
    public static let currentVersion = 1
    public var version = RideStats.currentVersion
    public var id: String
    public var startedAt: Date
    public var scooterSerial: String?
    public var modelID: Int
    public var distanceKm: Double
    public var movingS: Double
    public var maxKmh: Double
    public var avgKmh: Double
    public var climbM: Double?
    /// Net energy (drawn minus regen) and the distance it covers. nil without power readings.
    public var netWh: Double?
    public var batteryUsedPct: Int?
    public var bins: [SpeedBin]

    public init(id: String, startedAt: Date, scooterSerial: String?, modelID: Int, distanceKm: Double, movingS: Double,
                maxKmh: Double, avgKmh: Double, climbM: Double?, netWh: Double?, batteryUsedPct: Int?, bins: [SpeedBin]) {
        self.id = id; self.startedAt = startedAt; self.scooterSerial = scooterSerial; self.modelID = modelID
        self.distanceKm = distanceKm; self.movingS = movingS; self.maxKmh = maxKmh; self.avgKmh = avgKmh
        self.climbM = climbM; self.netWh = netWh; self.batteryUsedPct = batteryUsedPct; self.bins = bins
    }

    /// Net Wh per km over the whole ride, when it has power readings and went somewhere.
    public var whPerKm: Double? {
        guard let wh = netWh, distanceKm >= 0.3 else { return nil }
        let v = wh / distanceKm
        return v > 0 ? v : nil
    }

    public init(_ a: RideAnalysis) {
        let t = a.track, s = t.samples
        var bins: [String: SpeedBin] = [:]
        for i in s.indices.dropFirst() {
            guard s[i].seg == s[i - 1].seg else { continue }
            let dt = s[i].t - s[i - 1].t
            guard dt > 0, dt <= RideAnalysis.maxIntervalS else { continue }
            let km = a.cumulativeKm[i] - a.cumulativeKm[i - 1]
            let v = (a.speedKmh[i] + a.speedKmh[i - 1]) / 2
            guard km > 0, v >= RideAnalysis.movingKmh else { continue }
            let mode = s[i].mode ?? s[i - 1].mode
            let band = Int(v.rounded(.down))
            let key = "\(band)|\(mode.map(String.init) ?? "-")"
            var b = bins[key] ?? SpeedBin(kmh: band, mode: mode, km: 0, whKm: 0, wh: 0)
            b.km += km
            if let p0 = s[i - 1].powerW, let p1 = s[i].powerW {
                b.whKm += km
                b.wh += (p0 + p1) / 2 * dt / 3600
            }
            bins[key] = b
        }
        let net = a.energyWh.map { $0 - (a.regenWh ?? 0) }
        self.init(id: t.id, startedAt: Date(timeIntervalSince1970: t.startedAt), scooterSerial: t.scooterSerial,
                  modelID: t.modelID, distanceKm: a.distanceKm, movingS: a.movingS, maxKmh: a.maxKmh,
                  avgKmh: a.avgMovingKmh, climbM: a.elevationGainM, netWh: net, batteryUsedPct: a.batteryUsedPct,
                  bins: bins.values.sorted { ($0.kmh, $0.mode ?? -1) < ($1.kmh, $1.mode ?? -1) })
    }
}

// MARK: - Units

/// Formats Intelligence's numbers in the rider's units (miles by default).
public struct InsightUnits {
    public var metric: Bool
    public init(metric: Bool) { self.metric = metric }

    static let kmPerMile = 1.609344
    public var distanceName: String { metric ? "km" : "mi" }
    public var speedName: String { metric ? "km/h" : "mph" }

    /// A distance in the rider's unit, as a number.
    public func distanceValue(_ km: Double) -> Double { metric ? km : km / Self.kmPerMile }
    public func speedValue(_ kmh: Double) -> Double { metric ? kmh : kmh / Self.kmPerMile }
    /// Wh per rider's distance unit.
    public func efficiencyValue(_ whPerKm: Double) -> Double { metric ? whPerKm : whPerKm * Self.kmPerMile }

    public func distance(_ km: Double) -> String {
        let v = distanceValue(km)
        return (v < 10 ? number(v, 1) : number(v, 0)) + " " + distanceName
    }
    public func speed(_ kmh: Double) -> String { number(speedValue(kmh), 0) + " " + speedName }
    public func efficiency(_ whPerKm: Double) -> String { number(efficiencyValue(whPerKm), 0) + " Wh/" + distanceName }
    /// A number in the rider's locale (a decimal comma in German, French, Spanish, Italian and Dutch).
    public func number(_ v: Double, _ decimals: Int) -> String {
        String(format: "%.\(decimals)f", locale: .current, v)
    }
}

// MARK: - Battery health

/// What the recorded charges say about the pack. Capacity is "measured" the way the Battery page does it:
/// the energy that went in divided by the fraction of the pack it filled (charges adding 15 % or more).
public struct BatteryHealth: Equatable {
    public struct Point: Equatable { public var date: Date; public var wh: Double }
    public var points: [Point]
    /// Median of the latest three measurements.
    public var currentWh: Double
    /// Median of the first three measurements: the pack as Cruisr first measured it.
    public var firstWh: Double
    public var firstDate: Date
    /// The spec-sheet (or BMS-rated) pack size, for context.
    public var ratedWh: Double
    /// Percent of capacity lost since the first measurements (0 when it hasn't dropped). nil until the
    /// measurements span at least 30 days.
    public var fadePercent: Double?
    /// Fade per year from a straight-line fit, percent of the first capacity. nil until there are at least five
    /// measurements over 60 days or more.
    public var fadePerYearPercent: Double?
    /// The BMS's own health figure and cycle count, from the latest charge that reported them.
    public var reportedHealthPct: Int?
    public var cycles: Int?

    /// `currentWh` as a percent of the rated size.
    public var percentOfRated: Double { ratedWh > 0 ? currentWh / ratedWh * 100 : 0 }

    public static func from(charges: [ChargeSession], ratedWh: Double) -> BatteryHealth? {
        let sessions = charges.sorted { $0.startedAt < $1.startedAt }
        let pts = sessions.compactMap { c -> Point? in
            guard let wh = ChargeAnalysis(c).measuredPackWh, wh > 50 else { return nil }
            return Point(date: Date(timeIntervalSince1970: c.startedAt), wh: wh)
        }
        guard pts.count >= 3 else { return nil }
        let first = median(pts.prefix(3).map(\.wh)), current = median(pts.suffix(3).map(\.wh))
        let span = pts.last!.date.timeIntervalSince(pts.first!.date) / 86_400
        var fade: Double? = nil
        if span >= 30, pts.count >= 6 { fade = max(0, (first - current) / first * 100) }
        var perYear: Double? = nil
        if span >= 60, pts.count >= 5 {
            let xs = pts.map { $0.date.timeIntervalSince(pts[0].date) / 86_400 }, ys = pts.map(\.wh)
            if let slope = linearSlope(xs, ys) { perYear = max(0, -slope * 365 / first * 100) }
        }
        let latestReport = sessions.last { $0.reportedHealthPct != nil || $0.cycles != nil }
        return BatteryHealth(points: pts, currentWh: current, firstWh: first, firstDate: pts[0].date, ratedWh: ratedWh,
                             fadePercent: fade, fadePerYearPercent: perYear,
                             reportedHealthPct: latestReport?.reportedHealthPct, cycles: latestReport?.cycles)
    }
}

// MARK: - Personal range

/// Range from how you actually ride: net Wh/km over your recent rides.
public struct PersonalRange: Equatable {
    /// Distance-weighted Wh/km over `ridesUsed` recent rides.
    public var whPerKm: Double
    public var ridesUsed: Int
    /// Usable energy in a full pack, Wh (measured capacity when known, else rated × usable fraction).
    public var fullPackWh: Double
    /// Range on a full pack, km.
    public var fullRangeKm: Double { whPerKm > 0 ? fullPackWh / whPerKm : 0 }
    /// Range at a battery percentage, km.
    public func rangeKm(atPercent pct: Double) -> Double { fullRangeKm * max(0, min(100, pct)) / 100 }

    /// The rides it learns from: the latest `limit` with power readings that covered at least 1 km.
    public static func from(rides: [RideStats], fullPackWh: Double, limit: Int = 5) -> PersonalRange? {
        let used = rides.sorted { $0.startedAt > $1.startedAt }
            .filter { $0.distanceKm >= 1 && $0.whPerKm != nil }
            .prefix(limit)
        guard used.count >= 3 else { return nil }
        let km = used.reduce(0) { $0 + $1.distanceKm }, wh = used.reduce(0) { $0 + ($1.netWh ?? 0) }
        guard km > 0, wh > 0 else { return nil }
        return PersonalRange(whPerKm: wh / km, ridesUsed: used.count, fullPackWh: fullPackWh)
    }
}

/// "Do I have enough for this trip?", from your last rides.
public struct TripCheck: Equatable {
    public var distanceKm: Double
    public var neededPct: Double
    public var arrivalPct: Double
    public var enough: Bool
    public var ridesUsed: Int

    public static func check(distanceKm: Double, batteryPct: Double, range: PersonalRange,
                             reservePct: Double = 10) -> TripCheck {
        let needed = range.fullRangeKm > 0 ? distanceKm / range.fullRangeKm * 100 : 100
        let arrival = batteryPct - needed
        return TripCheck(distanceKm: distanceKm, neededPct: needed, arrivalPct: arrival,
                         enough: arrival >= reservePct, ridesUsed: range.ridesUsed)
    }

    public func sentence(_ u: InsightUnits) -> String {
        let n = "\(ridesUsed)", arrive = "\(Int(arrivalPct.rounded()))", need = "\(Int(neededPct.rounded()))"
        if enough {
            return L("Based on your last {0} rides, you have enough battery for this trip: you'd arrive with about {1}%%.", n, arrive)
        } else if arrivalPct > 0 {
            return L("Based on your last {0} rides, this trip would leave you with about {1}%%, below your reserve.", n, arrive)
        } else {
            return L("Based on your last {0} rides, this trip needs about {1}%% and you don't have enough battery for it.", n, need)
        }
    }
}

// MARK: - Efficient speed

/// How much energy each speed costs you, from every ride with power readings.
public struct SpeedEfficiency: Equatable {
    public struct Band: Equatable {
        /// Lower bound in the rider's unit (mph or km/h); the band is `low ..< low + 1`.
        public var low: Int
        public var distanceKm: Double
        public var whPerKm: Double
    }
    public var bands: [Band]
    /// The cheapest stretch of speeds: `bestLow ... bestHigh` in the rider's unit.
    public var bestLow: Int
    public var bestHigh: Int
    public var bestWhPerKm: Double
    public var unit: String

    /// Bands need 1 km of data each; the best window spans `window` units (3 mph or 5 km/h) and 3 km of riding.
    public static func from(rides: [RideStats], units: InsightUnits) -> SpeedEfficiency? {
        var km: [Int: Double] = [:], wh: [Int: Double] = [:]
        for r in rides {
            for b in r.bins where b.whKm > 0 {
                let mid = Double(b.kmh) + 0.5
                let band = Int(units.speedValue(mid).rounded(.down))
                km[band, default: 0] += b.whKm
                wh[band, default: 0] += b.wh
            }
        }
        let minSpeed = units.metric ? 8 : 5
        let bands = km.keys.sorted().compactMap { k -> Band? in
            guard k >= minSpeed, let d = km[k], d >= 1, let e = wh[k], e > 0 else { return nil }
            return Band(low: k, distanceKm: d, whPerKm: e / d)
        }
        guard bands.count >= 3, bands.reduce(0, { $0 + $1.distanceKm }) >= 15 else { return nil }
        let window = units.metric ? 5 : 3
        var best: (low: Int, cost: Double)? = nil
        for start in bands.map(\.low) {
            let inWindow = bands.filter { $0.low >= start && $0.low < start + window }
            let d = inWindow.reduce(0) { $0 + $1.distanceKm }
            guard inWindow.count >= 2, d >= 3 else { continue }
            let cost = inWindow.reduce(0) { $0 + $1.whPerKm * $1.distanceKm } / d
            if best == nil || cost < best!.cost { best = (start, cost) }
        }
        guard let b = best else { return nil }
        return SpeedEfficiency(bands: bands, bestLow: b.low, bestHigh: b.low + window, bestWhPerKm: b.cost,
                               unit: units.speedName)
    }
}

// MARK: - Achievements

public struct Achievements: Equatable {
    public struct Record: Equatable, Identifiable {
        public enum Kind: String, CaseIterable { case longestRide, longestTime, biggestClimb, mostEfficient, topSpeed, bestMonth }
        public var kind: Kind
        public var id: String { kind.rawValue }
        public var title: String
        public var value: String
        public var date: Date
        /// The ride it came from (nil for the best month).
        public var rideID: String?
    }
    public var records: [Record]
    public var totalKm: Double
    public var rideCount: Int
    /// Consecutive days with a ride, ending today or yesterday (0 when the streak is broken).
    public var currentStreakDays: Int
    public var longestStreakDays: Int
    /// Records the latest ride set (its kinds), so it can be celebrated once.
    public var newOnLatestRide: [Record.Kind]

    static let empty = Achievements(records: [], totalKm: 0, rideCount: 0, currentStreakDays: 0, longestStreakDays: 0,
                                    newOnLatestRide: [])

    public static func from(rides all: [RideStats], units: InsightUnits, now: Date,
                            calendar: Calendar = .current) -> Achievements {
        let rides = all.filter { $0.distanceKm >= 0.2 }.sorted { $0.startedAt < $1.startedAt }
        guard !rides.isEmpty else { return .empty }
        var records: [Record] = []
        func best(_ kind: Record.Kind, _ title: String, from list: [RideStats], by key: (RideStats) -> Double?,
                  lowest: Bool = false, format: (Double) -> String) {
            let scored = list.compactMap { r in key(r).map { (r, $0) } }
            guard let top = (lowest ? scored.min { $0.1 < $1.1 } : scored.max { $0.1 < $1.1 }) else { return }
            records.append(Record(kind: kind, title: title, value: format(top.1), date: top.0.startedAt, rideID: top.0.id))
        }
        best(.longestRide, L("Longest ride"), from: rides, by: { $0.distanceKm }, format: units.distance)
        best(.longestTime, L("Longest time riding"), from: rides, by: { $0.movingS > 60 ? $0.movingS : nil }) {
            let m = Int(($0 / 60).rounded()); return m >= 60 ? L("{0} h {1} min", "\(m / 60)", "\(m % 60)") : L("{0} min", "\(m)")
        }
        best(.biggestClimb, L("Biggest climb"), from: rides, by: { ($0.climbM ?? 0) >= 10 ? $0.climbM : nil }) {
            units.metric ? units.number($0, 0) + " m" : units.number($0 * 3.28084, 0) + " ft"
        }
        best(.mostEfficient, L("Most efficient ride"), from: rides.filter { $0.distanceKm >= 3 }, by: { $0.whPerKm },
             lowest: true, format: units.efficiency)
        best(.topSpeed, L("Top speed"), from: rides, by: { $0.maxKmh > 1 ? $0.maxKmh : nil }) {
            units.number(units.speedValue($0), 1) + " " + units.speedName
        }
        // Best calendar month by distance.
        var months: [DateComponents: (km: Double, date: Date)] = [:]
        for r in rides {
            let c = calendar.dateComponents([.year, .month], from: r.startedAt)
            let cur = months[c] ?? (0, calendar.date(from: c) ?? r.startedAt)
            months[c] = (cur.km + r.distanceKm, cur.date)
        }
        if let m = months.values.max(by: { $0.km < $1.km }), m.km > 0 {
            let f = DateFormatter(); f.calendar = calendar; f.setLocalizedDateFormatFromTemplate("MMMM yyyy")
            records.append(Record(kind: .bestMonth, title: L("Best month"), value: L("{0} in {1}", units.distance(m.km), f.string(from: m.date)),
                                  date: m.date, rideID: nil))
        }

        // Streaks of consecutive days.
        let days = Set(rides.map { calendar.startOfDay(for: $0.startedAt) }).sorted()
        var longest = 0, run = 0, prev: Date? = nil
        for d in days {
            if let p = prev, calendar.date(byAdding: .day, value: 1, to: p) == d { run += 1 } else { run = 1 }
            longest = max(longest, run); prev = d
        }
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let current = (prev == today || prev == yesterday) ? run : 0

        // Which records the latest ride set (only when there were earlier rides to beat).
        var fresh: [Record.Kind] = []
        if rides.count >= 3, let latest = rides.last {
            for r in records where r.rideID == latest.id && r.kind != .bestMonth { fresh.append(r.kind) }
        }
        return Achievements(records: records, totalKm: rides.reduce(0) { $0 + $1.distanceKm }, rideCount: rides.count,
                            currentStreakDays: current, longestStreakDays: longest, newOnLatestRide: fresh)
    }
}

// MARK: - Insights

public struct Insight: Equatable, Identifiable {
    public enum Kind: String {
        case rangeTrend, sweetSpot, ecoSavings, chargeSlower, maintenance, tripReady, batteryFade, rangeLost, newRecord, streak
    }
    public enum Tone: String { case good, info, warning }
    public var kind: Kind
    /// Stable within a report: the kind plus whatever it's about (a reminder's id).
    public var id: String
    public var symbol: String
    public var title: String
    public var detail: String
    public var tone: Tone
    /// Higher shows first.
    public var priority: Int
}

/// Everything Intelligence needs, gathered by the app for one scooter.
public struct IntelligenceInput {
    public var rides: [RideStats]
    public var charges: [ChargeSession]
    /// A charge being recorded now, if any.
    public var liveCharge: ChargeSession?
    public var reminders: [MaintenanceReminder]
    public var odometerKm: Double?
    public var batteryPct: Int?
    public var modelID: Int
    /// The BMS's rated capacity, Ah, when the scooter reports it.
    public var ratedCapacityAh: Double?
    public var units: InsightUnits
    public var now: Date

    public init(rides: [RideStats], charges: [ChargeSession], liveCharge: ChargeSession? = nil,
                reminders: [MaintenanceReminder] = [], odometerKm: Double? = nil, batteryPct: Int? = nil, modelID: Int,
                ratedCapacityAh: Double? = nil, units: InsightUnits, now: Date = Date()) {
        self.rides = rides; self.charges = charges; self.liveCharge = liveCharge; self.reminders = reminders
        self.odometerKm = odometerKm; self.batteryPct = batteryPct; self.modelID = modelID
        self.ratedCapacityAh = ratedCapacityAh; self.units = units; self.now = now
    }
}

public struct IntelligenceReport: Equatable {
    public var insights: [Insight]
    public var battery: BatteryHealth?
    /// Range lost to battery ageing, km, when both the fade and your Wh/km are known.
    public var rangeLostKm: Double?
    public var range: PersonalRange?
    public var speedEfficiency: SpeedEfficiency?
    public var achievements: Achievements
    /// What Intelligence is still waiting for, in plain words.
    public var learning: [String]
}

public enum Intelligence {
    /// Rated pack energy for a model: the BMS's rated Ah when reported, else the spec sheet.
    public static func ratedPackWh(modelID: Int, ratedCapacityAh: Double?) -> Double {
        VehicleProfile.defaults(forModel: modelID).adjusted(ratedCapacityAh: ratedCapacityAh).nominalPackWh
    }

    /// Usable energy in a full pack: measured capacity when known, else rated × the usable fraction.
    public static func fullPackWh(modelID: Int, ratedCapacityAh: Double?, battery: BatteryHealth?) -> Double {
        if let b = battery { return b.currentWh }
        let p = VehicleProfile.defaults(forModel: modelID).adjusted(ratedCapacityAh: ratedCapacityAh)
        return p.nominalPackWh * p.usableFraction
    }

    public static func report(_ input: IntelligenceInput) -> IntelligenceReport {
        let u = input.units, now = input.now
        var insights: [Insight] = []
        var learning: [String] = []
        let rides = input.rides.sorted { $0.startedAt > $1.startedAt }

        // Battery health and range.
        let rated = ratedPackWh(modelID: input.modelID, ratedCapacityAh: input.ratedCapacityAh)
        let battery = BatteryHealth.from(charges: input.charges, ratedWh: rated)
        let fullWh = fullPackWh(modelID: input.modelID, ratedCapacityAh: input.ratedCapacityAh, battery: battery)
        let range = PersonalRange.from(rides: rides, fullPackWh: fullWh)
        var rangeLostKm: Double? = nil
        if let b = battery, let fade = b.fadePercent, fade >= 2, let r = range {
            let lost = (b.firstWh - b.currentWh) / r.whPerKm
            if lost > 0 {
                rangeLostKm = lost
                insights.append(Insight(kind: .rangeLost, id: "rangeLost", symbol: "battery.75percent",
                    title: L("Your battery holds {0}%% less than when Cruisr first measured it", "\(Int(fade.rounded()))"),
                    detail: L("That's about {0} less range on a full charge at the way you ride.", u.distance(lost)),
                    tone: fade >= 10 ? .warning : .info, priority: 50))
            }
        }
        if battery == nil {
            let measurable = input.charges.filter { ChargeAnalysis($0).measuredPackWh != nil }.count
            learning.append(L("Battery capacity: {0} of 3 charges measured. A charge counts when it adds 15%% or more with Cruisr connected.", "\(measurable)"))
        } else if battery?.fadePercent == nil {
            learning.append(L("Battery ageing: needs six measured charges spread over at least 30 days."))
        }
        if range == nil {
            let usable = rides.filter { $0.distanceKm >= 1 && $0.whPerKm != nil }.count
            learning.append(L("Personal range: {0} of 3 rides. A ride counts when it covers {1} or more with the scooter connected.", "\(usable)", u.distance(1)))
        }

        // Month over month.
        if let t = monthTrend(rides, now: now), abs(t) >= 5 {
            let pct = Int(abs(t).rounded())
            insights.append(Insight(kind: .rangeTrend, id: "rangeTrend", symbol: t < 0 ? "chart.line.downtrend.xyaxis" : "chart.line.uptrend.xyaxis",
                title: t < 0 ? L("Your scooter is getting {0}%% less range than it did last month", "\(pct)")
                             : L("Your scooter is getting {0}%% more range than it did last month", "\(pct)"),
                detail: t < 0 ? L("Measured over the last 30 days against the 30 before. Cold weather, low tire pressure, hills and faster riding all cost range.")
                              : L("Measured over the last 30 days against the 30 before."),
                tone: t < 0 ? .warning : .good, priority: t < 0 ? 70 : 30))
        }

        // Efficient speed.
        let eff = SpeedEfficiency.from(rides: rides, units: u)
        if let e = eff {
            insights.append(Insight(kind: .sweetSpot, id: "sweetSpot", symbol: "gauge.with.dots.needle.33percent",
                title: L("Your most efficient speed is between {0} and {1} {2}", "\(e.bestLow)", "\(e.bestHigh)", e.unit),
                detail: L("At those speeds you use about {0}, from every ride with power readings.", u.efficiency(e.bestWhPerKm)),
                tone: .info, priority: 20))
        } else {
            learning.append(L("Efficient speed: needs about {0} of riding with power readings, at a few different speeds.", u.metric ? "15 km" : "10 mi"))
        }

        // Eco versus Sport on the last ride.
        if let eco = ecoSavings(rides) {
            let mode = ecoModeName(modelID: input.modelID)
            insights.append(Insight(kind: .ecoSavings, id: "ecoSavings", symbol: "leaf",
                title: L("You could have saved about {0}%% battery on your last ride by using {1} mode", "\(eco)", mode),
                detail: L("Compared with what your own {0} riding costs at the same speeds.", mode),
                tone: .info, priority: 40))
        }

        // Charging speed.
        if let slower = chargeSlower(history: input.charges, latest: input.liveCharge) {
            insights.append(Insight(kind: .chargeSlower, id: "chargeSlower", symbol: "bolt.badge.clock",
                title: L("Your battery is charging {0}%% slower than its historical average", "\(slower)"),
                detail: input.liveCharge != nil ? L("Compared with your past charges over the same part of the charge. A cold pack, a different charger or an ageing battery can all do this.")
                                                  : L("Your last charge, compared with the ones before it over the same part of the charge."),
                tone: .warning, priority: 60))
        }

        // Maintenance.
        for r in input.reminders {
            let st = r.status(odometerKm: input.odometerKm, now: now)
            if st.isDue {
                insights.append(Insight(kind: .maintenance, id: "maint-\(r.id)", symbol: "wrench.and.screwdriver",
                    title: L("Due now: {0}", IntelligenceText.localize(r.title)), detail: L("Mark it done in Maintenance when you've checked it."),
                    tone: .warning, priority: 80))
                continue
            }
            var soon: String? = nil
            if let left = st.kmLeft, let every = r.everyKm, left <= max(30, every * 0.1) {
                soon = L("It comes due in about {0}.", u.distance(max(0, left)))
            } else if let due = st.dueDate, due.timeIntervalSince(now) <= 7 * 86_400 {
                let days = max(0, Int((due.timeIntervalSince(now) / 86_400).rounded(.up)))
                soon = days <= 1 ? L("It comes due within a day.") : L("It comes due in {0} days.", "\(days)")
            }
            if let soon {
                insights.append(Insight(kind: .maintenance, id: "maint-\(r.id)", symbol: "wrench.and.screwdriver",
                    title: L("Coming up: {0}", IntelligenceText.localize(r.title)), detail: soon,
                    tone: .info, priority: 55))
            }
        }

        // Trip readiness on the latest ride's distance (a typical trip).
        if let r = range, let pct = input.batteryPct, let typical = typicalTripKm(rides) {
            let check = TripCheck.check(distanceKm: typical, batteryPct: Double(pct), range: r)
            insights.append(Insight(kind: .tripReady, id: "tripReady", symbol: check.enough ? "checkmark.seal" : "exclamationmark.triangle",
                title: check.enough ? L("Enough battery for your usual {0} ride", u.distance(typical))
                                    : L("Charge before your usual {0} ride", u.distance(typical)),
                detail: check.sentence(u), tone: check.enough ? .good : .warning, priority: check.enough ? 10 : 65))
        }

        // Records and streaks.
        let ach = Achievements.from(rides: rides, units: u, now: now)
        if let latest = rides.first, now.timeIntervalSince(latest.startedAt) < 3 * 86_400,
           let kind = ach.newOnLatestRide.first, let rec = ach.records.first(where: { $0.kind == kind }) {
            insights.append(Insight(kind: .newRecord, id: "record-\(latest.id)", symbol: "trophy",
                title: L("New personal record: {0}", rec.title), detail: L("{0} on your latest ride.", rec.value),
                tone: .good, priority: 45))
        }
        if ach.currentStreakDays >= 3 {
            insights.append(Insight(kind: .streak, id: "streak", symbol: "flame",
                title: L("{0}-day riding streak", "\(ach.currentStreakDays)"), detail: L("Your longest is {0} days.", "\(ach.longestStreakDays)"),
                tone: .good, priority: 15))
        }

        insights.sort { $0.priority > $1.priority }
        return IntelligenceReport(insights: insights, battery: battery, rangeLostKm: rangeLostKm, range: range,
                                  speedEfficiency: eff, achievements: ach, learning: learning)
    }

    // MARK: Rules

    /// Range change, percent, over the last 30 days against the 30 before (positive = more range). Needs 15 km
    /// with power readings in each window.
    static func monthTrend(_ rides: [RideStats], now: Date) -> Double? {
        func window(_ from: Double, _ to: Double) -> Double? {
            let list = rides.filter {
                let age = now.timeIntervalSince($0.startedAt) / 86_400
                return age >= from && age < to && $0.whPerKm != nil
            }
            let km = list.reduce(0) { $0 + $1.distanceKm }, wh = list.reduce(0) { $0 + ($1.netWh ?? 0) }
            return km >= 15 && wh > 0 ? wh / km : nil
        }
        guard let recent = window(0, 30), let before = window(30, 60) else { return nil }
        return (before / recent - 1) * 100
    }

    /// Battery % the latest ride would have saved in Eco (drive-mode code 2) instead of Sport (3 or 5), from your
    /// own Eco riding at the same speeds. nil unless most of the ride was Sport, Eco history covers most of its
    /// speeds, and the saving is at least 3 %.
    static func ecoSavings(_ rides: [RideStats]) -> Int? {
        guard let last = rides.first, let total = last.netWh, total > 0, let used = last.batteryUsedPct, used > 0 else { return nil }
        let sport = last.bins.filter { $0.mode == 3 || $0.mode == 5 }
        let sportKm = sport.reduce(0) { $0 + $1.km }
        guard sportKm >= 0.7 * last.distanceKm, sportKm >= 2 else { return nil }
        var ecoKm: [Int: Double] = [:], ecoWh: [Int: Double] = [:]
        for r in rides.dropFirst() { for b in r.bins where b.mode == 2 && b.whKm > 0 { ecoKm[b.kmh, default: 0] += b.whKm; ecoWh[b.kmh, default: 0] += b.wh } }
        guard ecoKm.values.reduce(0, +) >= 5 else { return nil }
        var covered = 0.0, actual = 0.0, asEco = 0.0
        for b in sport where b.whKm > 0 {
            guard let k = ecoKm[b.kmh], k >= 0.5, let w = ecoWh[b.kmh] else { continue }
            covered += b.whKm; actual += b.wh; asEco += b.whKm * w / k
        }
        let sportWithPower = sport.reduce(0) { $0 + $1.whKm }
        guard sportWithPower > 0, covered >= 0.6 * sportWithPower, actual > asEco else { return nil }
        // Scale the saved share of this ride's energy to the battery it used.
        let saved = (actual - asEco) / total * Double(used)
        return saved >= 3 ? Int(saved.rounded()) : nil
    }

    /// How much slower (percent) the latest charge is than the median of earlier ones, in the band (below 80 %,
    /// 80–90 %, 90 % and up) both cover. Needs three earlier charges in that band and a 15 % or bigger shortfall.
    static func chargeSlower(history: [ChargeSession], latest live: ChargeSession?) -> Int? {
        let sorted = history.sorted { $0.startedAt < $1.startedAt }
        guard let latest = live ?? sorted.last else { return nil }
        let earlier = sorted.filter { $0.id != latest.id }.map(ChargeAnalysis.init)
        let now = ChargeAnalysis(latest)
        for band in ChargeRateModel.Band.allCases {
            guard let rate = now.ratePctPerHour[band] else { continue }
            let past = earlier.compactMap { $0.ratePctPerHour[band] }.sorted()
            guard past.count >= 3 else { continue }
            let median = past[past.count / 2]
            guard median > 0 else { continue }
            let slower = (1 - rate / median) * 100
            return slower >= 15 ? Int(slower.rounded()) : nil
        }
        return nil
    }

    /// What this model calls its economy drive mode (code 2): Eco on the UT5 MAX, Drive on the ST3 Pro.
    public static func ecoModeName(modelID: Int) -> String {
        let label = DriveMode.label(productID: ModelCatalog.driveModeProduct(for: modelID), code: 2)
        return label.contains("raw") ? "Eco" : label.capitalized
    }

    /// The median distance of the last five rides over 1 km.
    static func typicalTripKm(_ rides: [RideStats]) -> Double? {
        let d = rides.filter { $0.distanceKm >= 1 }.prefix(5).map(\.distanceKm)
        return d.count >= 3 ? median(Array(d)) : nil
    }
}

// MARK: - Helpers

/// Translation hook. NaveeCore builds Intelligence's sentences from English templates with numbered slots
/// ("{0}% less range"); the app sets `localize` to look each template up in its String Catalog, so a translation
/// can put the slots in its own order. Off-device (tests, the CLI) the English template is used as is.
public enum IntelligenceText {
    public static var localize: (String) -> String = { $0 }
}

/// A translated template with its slots filled.
func L(_ template: String, _ args: String...) -> String {
    var s = IntelligenceText.localize(template)
    // Templates write a literal percent as %% so the String Catalog doesn't read it as a format specifier.
    s = s.replacingOccurrences(of: "%%", with: "%")
    for (i, a) in args.enumerated() { s = s.replacingOccurrences(of: "{\(i)}", with: a) }
    return s
}

func median(_ xs: [Double]) -> Double {
    let s = xs.sorted()
    guard !s.isEmpty else { return 0 }
    return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
}

func linearSlope(_ xs: [Double], _ ys: [Double]) -> Double? {
    let n = Double(xs.count)
    guard xs.count == ys.count, xs.count >= 2 else { return nil }
    let mx = xs.reduce(0, +) / n, my = ys.reduce(0, +) / n
    let sxx = zip(xs, xs).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - mx) }
    guard sxx > 0 else { return nil }
    return zip(xs, ys).reduce(0) { $0 + ($1.0 - mx) * ($1.1 - my) } / sxx
}

