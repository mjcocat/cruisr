// Charge recording: notice when the scooter starts and stops charging, log the session, and work out what it
// tells us — energy added, charging power, how fast each part of the charge goes, a time-to-full estimate that
// learns from past charges (the last 10–20 % is always slower), and the pack's real capacity over time. Pure
// Swift so it's unit-tested off-device.

// MARK: - Stored session

public struct ChargeSample: Codable, Equatable {
    /// Seconds since 1970 (UTC).
    public var t: Double
    public var pct: Int?
    public var voltage: Double?
    /// Pack current, A. Negative while charging (the scooter's sign convention).
    public var current: Double?
    public var tempC: Double?

    public init(t: Double, pct: Int?, voltage: Double? = nil, current: Double? = nil, tempC: Double? = nil) {
        self.t = t; self.pct = pct; self.voltage = voltage; self.current = current; self.tempC = tempC
    }

    /// Power going into the pack, W (positive while charging).
    public var chargeW: Double? {
        guard let v = voltage, let a = current, a < 0 else { return nil }
        return v * -a
    }
}

public struct ChargeSession: Codable, Equatable, Identifiable {
    public var formatVersion = 1
    public var id: String
    public var scooterName: String
    public var scooterSerial: String?
    public var modelID: Int
    public var startedAt: Double
    public var endedAt: Double?
    public var samples: [ChargeSample]
    /// The scooter's charge limit at the time (nil or 0 = charges to 100 %).
    public var limitPct: Int?
    /// What the battery reported about itself during this charge.
    public var reportedHealthPct: Int?
    public var cycles: Int?
    public var ratedAh: Double?

    public init(id: String, scooterName: String, scooterSerial: String? = nil, modelID: Int, startedAt: Double,
                samples: [ChargeSample] = []) {
        self.id = id; self.scooterName = scooterName; self.scooterSerial = scooterSerial; self.modelID = modelID
        self.startedAt = startedAt; self.samples = samples
    }

    public var targetPct: Int { (limitPct ?? 0) > 0 ? limitPct! : 100 }
    public var startPct: Int? { samples.first(where: { $0.pct != nil })?.pct }
    public var endPct: Int? { samples.last(where: { $0.pct != nil })?.pct }
}

extension ChargeSession {
    /// Whether this charge was logged on the given scooter: by serial, or by name for a charge logged before the
    /// scooter's serial had been read.
    public func isFrom(serial: String, name: String?) -> Bool {
        if let mine = scooterSerial.map(Session.normalizedSerial), !mine.isEmpty {
            return mine == Session.normalizedSerial(serial)
        }
        guard let name, !name.isEmpty else { return false }
        return scooterName == name
    }
}

// MARK: - Detecting a charge

public enum ChargeDetector {
    /// Charging if the battery says so or current is flowing in.
    public static func isCharging(current: Double?, chargingState: Int?) -> Bool {
        (chargingState ?? 0) != 0 || (current ?? 0) < -0.3
    }
}

/// Turns a stream of readings into charge sessions: starts after charging has been seen for a little while,
/// keeps a sample every half minute (or on each 1 % step), and ends once charging has stopped for a while.
public struct ChargeTracker {
    public enum Event: Equatable { case none, started, sampled, ended }

    public var startAfterS = 20.0
    public var endAfterS = 90.0
    public var sampleEveryS = 30.0

    public private(set) var active = false
    private var chargingSince: Double?
    private var idleSince: Double?
    private var lastKept: ChargeSample?

    public init() {}

    /// Feed one reading. On `.started` the caller opens a session (with this sample as its first); on `.sampled`
    /// it appends the sample; on `.ended` it closes the session.
    public mutating func update(_ s: ChargeSample, charging: Bool) -> Event {
        if charging { idleSince = nil; if chargingSince == nil { chargingSince = s.t } }
        else { chargingSince = nil; if idleSince == nil { idleSince = s.t } }

        if !active {
            if let since = chargingSince, s.t - since >= startAfterS { active = true; lastKept = s; return .started }
            return .none
        }
        if let since = idleSince, s.t - since >= endAfterS {
            active = false; lastKept = nil; chargingSince = nil
            return .ended
        }
        if let last = lastKept, s.t - last.t < sampleEveryS, s.pct == last.pct { return .none }
        lastKept = s
        return .sampled
    }

    /// The connection dropped or the app is closing: end any session.
    public mutating func reset() -> Event {
        defer { active = false; lastKept = nil; chargingSince = nil; idleSince = nil }
        return active ? .ended : .none
    }
}

// MARK: - Analysis

public struct ChargeSeriesPoint: Equatable {
    public var elapsedS: Double
    public var pct: Int?
    public var powerW: Double?
    public var tempC: Double?
}

public struct ChargeAnalysis {
    public let session: ChargeSession
    public let durationS: Double
    public let pctAdded: Int
    /// Energy that went into the pack (as the battery measures it, so charger losses aren't included).
    public let energyWh: Double?
    public let avgPowerW: Double?
    public let peakPowerW: Double?
    public let maxTempC: Double?
    /// % per hour in each band (below 80 %, 80–90 %, 90 % and up), when the session covered enough of it.
    public let ratePctPerHour: [ChargeRateModel.Band: Double]

    public init(_ session: ChargeSession) {
        self.session = session
        let s = session.samples
        durationS = max(0, (session.endedAt ?? s.last?.t ?? session.startedAt) - (s.first?.t ?? session.startedAt))
        pctAdded = max(0, (session.endPct ?? 0) - (session.startPct ?? 0))
        var wh = 0.0, any = false, powerT = 0.0
        for i in s.indices.dropFirst() {
            guard let p0 = s[i - 1].chargeW, let p1 = s[i].chargeW else { continue }
            let dt = s[i].t - s[i - 1].t
            guard dt > 0, dt <= 600 else { continue }
            wh += (p0 + p1) / 2 * dt / 3600; powerT += dt; any = true
        }
        energyWh = any ? wh : nil
        avgPowerW = powerT > 0 ? wh * 3600 / powerT : nil
        peakPowerW = s.compactMap(\.chargeW).max()
        maxTempC = s.compactMap(\.tempC).max()

        // Rate per band: time spent going from the band's first to last whole percent seen in it.
        var rates: [ChargeRateModel.Band: Double] = [:]
        for band in ChargeRateModel.Band.allCases {
            let inBand = s.filter { $0.pct.map(band.contains) ?? false }
            guard let a = inBand.first, let b = inBand.last, let pa = a.pct, let pb = b.pct, pb - pa >= 3, b.t > a.t else { continue }
            rates[band] = Double(pb - pa) / ((b.t - a.t) / 3600)
        }
        ratePctPerHour = rates
    }

    /// Pack capacity this charge implies: energy in / fraction added. Only from charges that added 15 % or more.
    public var measuredPackWh: Double? {
        guard let e = energyWh, pctAdded >= 15 else { return nil }
        return e / Double(pctAdded) * 100
    }

    public func series(maxPoints: Int = 200) -> [ChargeSeriesPoint] {
        let s = session.samples
        guard let t0 = s.first?.t else { return [] }
        let stride = max(1, Int((Double(s.count) / Double(max(1, maxPoints))).rounded(.up)))
        var out: [ChargeSeriesPoint] = []
        var i = 0
        while i < s.count {
            out.append(ChargeSeriesPoint(elapsedS: s[i].t - t0, pct: s[i].pct, powerW: s[i].chargeW, tempC: s[i].tempC))
            if i == s.count - 1 { break }
            i = min(i + stride, s.count - 1)
        }
        return out
    }
}

// MARK: - Time to full

/// Estimates how long a charge will take. Lithium packs charge at a steady rate up to roughly 80 % and then
/// slow down as the charger tapers, so the estimate works band by band: the live current sets the pace now,
/// and past charges (when there are any) say how much slower each later band goes.
public struct ChargeRateModel {
    public enum Band: Int, CaseIterable, Codable {
        case bulk, taper, top   // below 80 %, 80–90 %, 90 % and up
        public func contains(_ pct: Int) -> Bool {
            switch self { case .bulk: return pct < 80; case .taper: return pct >= 80 && pct < 90; case .top: return pct >= 90 }
        }
        var range: ClosedRange<Int> {
            switch self { case .bulk: return 0...80; case .taper: return 80...90; case .top: return 90...100 }
        }
        static func of(_ pct: Int) -> Band { pct < 80 ? .bulk : (pct < 90 ? .taper : .top) }
    }

    /// Typical slowdown of each band relative to the bulk rate, used until there's history.
    static let defaultFactor: [Band: Double] = [.bulk: 1.0, .taper: 0.6, .top: 0.35]
    /// Used when there's neither a live current nor history.
    static let defaultBulkPctPerHour = 22.0

    /// Median rate per band from past charges.
    public let learned: [Band: Double]

    public init(history: [ChargeAnalysis]) {
        var l: [Band: Double] = [:]
        for band in Band.allCases {
            let rates = history.compactMap { $0.ratePctPerHour[band] }.sorted()
            if !rates.isEmpty { l[band] = rates[rates.count / 2] }
        }
        learned = l
    }

    /// Rate for a band, %/h. `liveBulk` is the bulk-equivalent rate implied by the current right now.
    func rate(_ band: Band, liveBulk: Double?) -> Double {
        // How much slower this band is than bulk: from history when both are known, else the default.
        let factor: Double
        if let b = learned[.bulk], let x = learned[band], b > 0 { factor = x / b } else { factor = ChargeRateModel.defaultFactor[band]! }
        if let live = liveBulk { return live * factor }
        if let x = learned[band] { return x }
        return (learned[.bulk] ?? ChargeRateModel.defaultBulkPctPerHour) * factor
    }

    /// Minutes from `pct` to `target`. `amps` (negative while charging) and `ratedAh` give the live pace.
    public func minutesToTarget(pct: Int, target: Int, amps: Double?, ratedAh: Double?) -> Double? {
        guard target > pct else { return nil }
        // Live current → % per hour, scaled back to what the bulk band would be at this point of the charge.
        var liveBulk: Double? = nil
        if let a = amps, a < -0.3, let ah = ratedAh, ah > 0 {
            let now = -a / ah * 100
            let band = Band.of(pct)
            let f: Double
            if let b = learned[.bulk], let x = learned[band], b > 0 { f = x / b } else { f = ChargeRateModel.defaultFactor[band]! }
            liveBulk = now / f
        }
        var hours = 0.0
        var p = pct
        while p < target {
            let band = Band.of(p)
            let bandEnd = min(target, band == .top ? 100 : band.range.upperBound)
            let r = rate(band, liveBulk: liveBulk)
            guard r > 0 else { return nil }
            hours += Double(bandEnd - p) / r
            p = bandEnd
        }
        return hours * 60
    }
}

// MARK: - Sample charge (demo mode and previews)

public enum SampleCharge {
    /// A believable evening charge from `fromPct` to 100 %: steady to 80 %, tapering after, warming slightly.
    public static func make(startedAt: Double, fromPct: Int = 28, scooterName: String = "UT5 MAX (demo)",
                            modelID: Int = 25382, ratedAh: Double = 13.5) -> ChargeSession {
        var samples: [ChargeSample] = []
        var t = startedAt
        var pct = Double(fromPct)
        while pct < 100 {
            let amps: Double = pct < 80 ? 3.0 : (pct < 90 ? 1.8 : 1.0)
            let volts = 44 + pct * 0.106
            samples.append(ChargeSample(t: t, pct: Int(pct), voltage: volts, current: -amps, tempC: 22 + min(8, pct / 12)))
            pct += amps / ratedAh * 100 / 120   // 30 s steps
            t += 30
        }
        samples.append(ChargeSample(t: t, pct: 100, voltage: 54.6, current: -0.2, tempC: 27))
        var s = ChargeSession(id: "charge-sample-\(Int(startedAt))", scooterName: scooterName, modelID: modelID,
                              startedAt: startedAt, samples: samples)
        s.endedAt = t + 60
        s.reportedHealthPct = 97
        s.cycles = 41
        s.ratedAh = ratedAh
        return s
    }
}
