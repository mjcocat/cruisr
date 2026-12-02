// Range planning on top of the energy model: "will I make it, with how much left, and if not, what do I
// change?" — plus the live side: measure what the trip is actually costing, fold that back into the
// forecast, and decide (with hysteresis, so it doesn't nag) when to warn the rider.

public enum RangeVerdict: Equatable {
    /// Arrives with at least reserve + buffer.
    case comfortable
    /// Arrives above the reserve but inside the buffer.
    case tight
    /// Won't arrive above the reserve at the planned speed, but will at or below `maxKmh`.
    case slowDown(maxKmh: Double)
    /// Won't make it even riding slowly. `shortM` = how far short of the destination the pack runs flat.
    case cannotReach(shortM: Double)

    /// 0 = best … 3 = worst, for escalation logic.
    public var severity: Int {
        switch self { case .comfortable: return 0; case .tight: return 1; case .slowDown: return 2; case .cannotReach: return 3 }
    }
}

public struct RangeForecast: Equatable {
    /// Route distance still to ride, m.
    public var remainingM: Double
    /// Battery energy predicted for the rest of the route, Wh (net of regen).
    public var neededWh: Double
    /// Predicted battery % on arrival (may be negative = would run out).
    public var arrivalPercent: Double
    /// Distance from here until the pack is empty (0% displayed), following this route and then continuing
    /// on flat road at the same speed past the destination. This is the "miles to empty" number.
    public var rangeToEmptyM: Double
    /// Distance from here at which the pack would hit the reserve, if that happens before the destination.
    public var reserveHitM: Double?
    public var verdict: RangeVerdict
    /// Learned × this-trip factor that was used.
    public var consumptionFactor: Double
    public init(remainingM: Double, neededWh: Double, arrivalPercent: Double, rangeToEmptyM: Double,
                reserveHitM: Double?, verdict: RangeVerdict, consumptionFactor: Double) {
        self.remainingM = remainingM; self.neededWh = neededWh; self.arrivalPercent = arrivalPercent
        self.rangeToEmptyM = rangeToEmptyM; self.reserveHitM = reserveHitM; self.verdict = verdict
        self.consumptionFactor = consumptionFactor
    }

    /// Effective Wh/km over the rest of the route (for display).
    public var whPerKm: Double { remainingM > 0 ? neededWh / (remainingM / 1000) : 0 }
}

public struct RangePlanner {
    public var model: EnergyModel
    public var reservePercent: Double
    public var bufferPercent: Double
    public var minAdviseKmh: Double

    public init(model: EnergyModel, reservePercent: Double = 5, bufferPercent: Double = 10, minAdviseKmh: Double = 12) {
        self.model = model; self.reservePercent = reservePercent
        self.bufferPercent = bufferPercent; self.minAdviseKmh = minAdviseKmh
    }

    /// Forecast for the rest of `segments`, starting `progressM` along the route.
    /// - Parameters:
    ///   - factor: consumption multiplier to use (defaults to the model's learned factor; pass the live
    ///     blended factor during a trip).
    public func forecast(segments: [RouteSegment], progressM: Double = 0, pack: PackState, cruiseKmh: Double,
                         weather: RideWeather = .calm, factor: Double? = nil) -> RangeForecast {
        let k = factor ?? model.learnedFactor
        let full = model.fullPackUsableWh(pack)
        let toEmptyWh = max(0, pack.percent / 100 * full)
        let toReserveWh = max(0, (pack.percent - reservePercent) / 100 * full)
        let base = run(segments, progressM, cruiseKmh, weather, k, toEmptyWh: toEmptyWh, toReserveWh: toReserveWh)
        let arrival = pack.percent - base.wh / full * 100

        let verdict: RangeVerdict
        if arrival >= reservePercent + bufferPercent { verdict = .comfortable }
        else if arrival >= reservePercent { verdict = .tight }
        else if let v = slowestNeededSpeed(segments, progressM, pack, cruiseKmh, weather, k) { verdict = .slowDown(maxKmh: v) }
        else {
            // Short-fall measured at the slowest sensible speed, since that's the best case.
            let slow = run(segments, progressM, minAdviseKmh, weather, k, toEmptyWh: toEmptyWh, toReserveWh: toReserveWh)
            verdict = .cannotReach(shortM: max(0, base.remaining - min(slow.rangeToEmpty, base.remaining)))
        }
        return RangeForecast(remainingM: base.remaining, neededWh: base.wh, arrivalPercent: arrival,
                             rangeToEmptyM: base.rangeToEmpty, reserveHitM: base.reserveHit,
                             verdict: verdict, consumptionFactor: k)
    }

    /// Highest whole km/h (≤ cruise, ≥ minAdviseKmh) that arrives at or above the reserve; nil if none does.
    func slowestNeededSpeed(_ segs: [RouteSegment], _ progressM: Double, _ pack: PackState, _ cruise: Double,
                            _ w: RideWeather, _ k: Double) -> Double? {
        let full = model.fullPackUsableWh(pack)
        var v = (cruise - 1).rounded(.down)
        while v >= minAdviseKmh {
            let wh = run(segs, progressM, v, w, k, toEmptyWh: .infinity, toReserveWh: .infinity).wh
            if pack.percent - wh / full * 100 >= reservePercent { return v }
            v -= 1
        }
        return nil
    }

    private struct Run { var wh: Double; var remaining: Double; var rangeToEmpty: Double; var reserveHit: Double? }

    private func run(_ segs: [RouteSegment], _ progressM: Double, _ kmh: Double, _ w: RideWeather, _ k: Double,
                     toEmptyWh: Double, toReserveWh: Double) -> Run {
        var m = model; m.learnedFactor = k
        var wh = 0.0, travelled = 0.0
        var empty: Double?, reserve: Double?
        for s in segs where s.endM > progressM {
            let start = max(s.startM, progressM)
            let frac = (s.endM - start) / s.lengthM
            let len = s.endM - start
            let e = m.predictedWh(lengthM: len, climbM: s.climbM * frac, speedKmh: kmh, bearingDeg: s.bearingDeg, weather: w)
            // Locate where within this stretch a threshold is crossed (linear within the stretch).
            if reserve == nil, e > 0, wh + e > toReserveWh { reserve = travelled + len * max(0, (toReserveWh - wh) / e) }
            if empty == nil, e > 0, wh + e > toEmptyWh { empty = travelled + len * max(0, (toEmptyWh - wh) / e) }
            wh += e; travelled += len
        }
        if empty == nil {
            // Past the destination: keep riding flat at the same speed until the pack is empty.
            let perM = max(0.001, m.predictedWh(lengthM: 1000, climbM: 0, speedKmh: kmh, bearingDeg: nil, weather: .calm) / 1000)
            empty = travelled + max(0, toEmptyWh - wh) / perM
        }
        return Run(wh: wh, remaining: travelled, rangeToEmpty: empty!, reserveHit: reserve)
    }

    /// Physics-only (no learned factor) Wh for the part of the route between two along-distances at a given
    /// speed — what the model *thought* a just-ridden stretch would cost, to compare against what it did.
    public func modelledWh(segments: [RouteSegment], fromM: Double, toM: Double, speedKmh: Double,
                           weather: RideWeather = .calm) -> Double {
        guard toM > fromM else { return 0 }
        var wh = 0.0
        for s in segments where s.endM > fromM && s.startM < toM {
            let a = max(s.startM, fromM), b = min(s.endM, toM)
            let frac = (b - a) / s.lengthM
            wh += model.physicsWh(lengthM: b - a, climbM: s.climbM * frac, speedKmh: speedKmh, bearingDeg: s.bearingDeg, weather: weather)
        }
        return wh
    }
}

/// Measures what this trip has actually cost and turns it into a live consumption factor.
///
/// Two independent meters: integrated pack power (V × A, fine-grained but only as good as the current
/// sensor) and the pack's own state-of-charge (coarse — 1% steps — but it's the number the rider sees and
/// the one the arrival % is expressed in). We take the larger of power-Wh and the SoC drop minus one step
/// of quantisation, so a current sensor that under-reads can't make the forecast optimistic.
public struct TripEnergyMeter: Codable, Equatable {
    public private(set) var startPercent: Double
    public private(set) var fullUsableWh: Double
    public private(set) var powerWh: Double = 0
    public private(set) var modelledWh: Double = 0
    private var lastPowerMs: Int64?

    public init(startPercent: Double, fullUsableWh: Double) {
        self.startPercent = startPercent; self.fullUsableWh = fullUsableWh
    }

    /// Add a pack power sample (W; positive = discharging). Gaps over 5 s are capped (lost BLE packets).
    public mutating func addPower(watts: Double, atMs: Int64) {
        if let last = lastPowerMs, atMs > last {
            let dt = Double(min(atMs - last, 5_000)) / 1000
            powerWh += watts * dt / 3600
        }
        lastPowerMs = atMs
    }

    /// Add what the model predicted for a stretch just ridden.
    public mutating func addModelled(_ wh: Double) { modelledWh += wh }

    /// Best estimate of energy actually used so far, Wh.
    public func actualWh(currentPercent: Double) -> Double {
        let socDrop = max(0, startPercent - currentPercent - 1) / 100 * fullUsableWh
        return max(powerWh, socDrop)
    }

    /// Blend the prior (learned) factor with this trip's evidence. `priorWeightWh` is how many Wh of trip
    /// evidence it takes to count as much as the prior — early in a ride the prior dominates; after a few km
    /// the trip speaks for itself (headwind today, heavy backpack, cold tires…).
    public func blendedFactor(prior: Double, currentPercent: Double, priorWeightWh: Double = 25) -> Double {
        let m = max(0, modelledWh)
        let k = (prior * priorWeightWh + actualWh(currentPercent: currentPercent)) / (priorWeightWh + m)
        return min(3, max(0.5, k))
    }

    /// End-of-trip update to the long-term learned factor (slow EWMA; ignores short trips).
    public func updatedLearnedFactor(prior: Double, endPercent: Double) -> Double {
        guard modelledWh >= 15 else { return prior }
        let trip = min(3, max(0.5, actualWh(currentPercent: endPercent) / modelledWh))
        return min(2, max(0.6, 0.8 * prior + 0.2 * trip))
    }
}

/// What to tell the rider. Equatable so the UI can diff.
public enum RangeAlert: Equatable {
    case tight(arrivalPercent: Int)
    case slowDown(maxKmh: Double, arrivalPercent: Int)
    case cannotReach(shortM: Double)
    case recovered(arrivalPercent: Int)
}

/// Turns a stream of forecasts into a small number of alerts. Rules (EV-nav style):
///  - a worse verdict must hold for `escalateAfterS` before it's announced (one bad GPS fix or a hill
///    climb's power spike shouldn't trigger a warning);
///  - "recovered" needs the better state to hold for `recoverAfterS` *and* only fires after a warning;
///  - an unresolved slow-down / can't-reach is repeated every `repeatAfterS`, or sooner if the advised
///    speed drops by ≥ 3 km/h.
public struct RangeAlertMonitor {
    public var escalateAfterS: Double
    public var recoverAfterS: Double
    public var repeatAfterS: Double

    private var announcedSeverity = 0
    private var announcedSpeed: Double?
    private var lastAnnounceS: Double = -.infinity
    private var candidateSeverity = 0
    private var candidateSinceS: Double = 0

    public init(escalateAfterS: Double = 10, recoverAfterS: Double = 30, repeatAfterS: Double = 180) {
        self.escalateAfterS = escalateAfterS; self.recoverAfterS = recoverAfterS; self.repeatAfterS = repeatAfterS
    }

    /// The pre-ride check is announced immediately (no hold time) — call this once when navigation starts.
    public mutating func initial(_ f: RangeForecast, nowS: Double) -> RangeAlert? {
        candidateSeverity = f.verdict.severity; candidateSinceS = nowS
        guard f.verdict.severity > 0 else { return nil }
        return announce(f, nowS)
    }

    public mutating func update(_ f: RangeForecast, nowS: Double) -> RangeAlert? {
        let sev = f.verdict.severity
        if sev != candidateSeverity { candidateSeverity = sev; candidateSinceS = nowS }
        let held = nowS - candidateSinceS

        if sev > announcedSeverity, held >= escalateAfterS { return announce(f, nowS) }
        if sev < announcedSeverity, held >= recoverAfterS {
            let wasWarning = announcedSeverity >= 2
            announcedSeverity = sev; announcedSpeed = nil; lastAnnounceS = nowS
            return wasWarning ? .recovered(arrivalPercent: Int(f.arrivalPercent.rounded())) : nil
        }
        if sev == announcedSeverity, sev >= 2 {
            if case .slowDown(let v) = f.verdict, let prev = announcedSpeed, prev - v >= 3, held >= escalateAfterS {
                return announce(f, nowS)
            }
            if nowS - lastAnnounceS >= repeatAfterS { return announce(f, nowS) }
        }
        return nil
    }

    private mutating func announce(_ f: RangeForecast, _ nowS: Double) -> RangeAlert {
        announcedSeverity = f.verdict.severity; lastAnnounceS = nowS
        let arrive = Int(f.arrivalPercent.rounded())
        switch f.verdict {
        case .comfortable: announcedSpeed = nil; return .recovered(arrivalPercent: arrive)
        case .tight: announcedSpeed = nil; return .tight(arrivalPercent: arrive)
        case .slowDown(let v): announcedSpeed = v; return .slowDown(maxKmh: v, arrivalPercent: arrive)
        case .cannotReach(let s): announcedSpeed = nil; return .cannotReach(shortM: s)
        }
    }
}
