// Ride recording: what a recorded ride stores, how fixes are filtered as they arrive, when a ride starts and
// stops by itself, and everything the ride screens show (distance, moving time, speeds, energy, elevation,
// stops, splits, speed zones, the speed colours on the map, chart series, GPX). Pure Swift, so the numbers
// are unit-tested off-device; the app only feeds it CoreLocation fixes and scooter readings.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

// MARK: - Stored ride

/// One point of a ride: a GPS fix plus whatever the scooter reported at that moment.
public struct RideSample: Codable, Equatable {
    /// Seconds since 1970 (UTC).
    public var t: Double
    public var lat: Double
    public var lon: Double
    /// GPS altitude, metres (nil when unknown).
    public var altM: Double?
    /// Horizontal accuracy, metres.
    public var accM: Double?
    /// GPS speed, km/h, only when the fix measured it well.
    public var gpsKmh: Double?
    /// The scooter's own speed reading, km/h.
    public var scooterKmh: Double?
    public var batteryPct: Int?
    /// Pack voltage (V) and current (A, positive = drawing, negative = regen/charging).
    public var voltage: Double?
    public var current: Double?
    public var tempC: Double?
    /// The scooter's raw drive-mode code (2 Eco/Drive, 3 Sport, 11 Walk on most models), for Intelligence.
    public var mode: Int?
    /// Recording segment: it goes up by one after each pause, so a pause's gap is never drawn or counted.
    public var seg: Int

    public init(t: Double, lat: Double, lon: Double, altM: Double? = nil, accM: Double? = nil, gpsKmh: Double? = nil,
                scooterKmh: Double? = nil, batteryPct: Int? = nil, voltage: Double? = nil, current: Double? = nil,
                tempC: Double? = nil, seg: Int = 0, mode: Int? = nil) {
        self.t = t; self.lat = lat; self.lon = lon; self.altM = altM; self.accM = accM; self.gpsKmh = gpsKmh
        self.scooterKmh = scooterKmh; self.batteryPct = batteryPct; self.voltage = voltage; self.current = current
        self.tempC = tempC; self.seg = seg; self.mode = mode
    }

    public var point: GeoPoint { GeoPoint(lat: lat, lon: lon) }
    /// Electrical power, W (positive = drawing).
    public var powerW: Double? { if let v = voltage, let a = current { return v * a } else { return nil } }
}

/// A recorded ride, as saved to disk (one JSON file per ride).
public struct RideTrack: Codable, Equatable, Identifiable {
    public var formatVersion = 1
    public var id: String
    /// The rider's own title; nil = generated ("Evening ride").
    public var name: String?
    public var scooterName: String
    /// The scooter's serial, so rides can be listed per scooter (nil in rides from before it was stored).
    public var scooterSerial: String?
    public var modelID: Int
    public var startedAt: Double
    public var endedAt: Double?
    public var samples: [RideSample]
    public var odometerStartKm: Double?
    public var odometerEndKm: Double?
    /// Place names for the start and end, filled in by the app (reverse geocoding) when available.
    public var startPlace: String?
    public var endPlace: String?
    /// Seconds spent paused by the rider (excluded from elapsed-in-ride figures).
    public var pausedSeconds: Double = 0

    public init(id: String, scooterName: String, modelID: Int, startedAt: Double, samples: [RideSample] = []) {
        self.id = id; self.scooterName = scooterName; self.modelID = modelID; self.startedAt = startedAt
        self.samples = samples
    }

    /// The title to show: the rider's own, or the time of day ("Morning ride").
    public func title(hourOfDay: Int) -> String {
        if let n = name, !n.isEmpty { return n }
        switch hourOfDay {
        case 5..<12: return "Morning ride"
        case 12..<17: return "Afternoon ride"
        case 17..<21: return "Evening ride"
        default: return "Night ride"
        }
    }
}

// MARK: - Live filtering

/// Decides which incoming fixes a ride keeps. GPS wanders while standing still and occasionally jumps; a
/// recording should keep the path clean without losing real movement or the scooter's readings.
public struct RideSampleFilter {
    /// Fixes worse than this are dropped.
    public var maxAccuracyM = 25.0
    /// A new point is kept once it's this far from the last kept one…
    public var minSpacingM = 4.0
    /// …or this long after it (so battery/power keep coming while stopped).
    public var maxGapS = 10.0
    /// Faster than this between two fixes is a GPS jump, not a scooter.
    public var implausibleKmh = 90.0

    public init() {}

    /// Whether to keep `s`, given the last kept sample.
    public func keep(_ s: RideSample, after last: RideSample?) -> Bool {
        if let acc = s.accM, acc < 0 || acc > maxAccuracyM { return false }
        guard let last, last.seg == s.seg else { return true }
        let dt = s.t - last.t
        guard dt > 0 else { return false }
        let d = Geo.distanceM(last.point, s.point)
        if d / dt * 3.6 > implausibleKmh, d > 30 { return false }
        return d >= minSpacingM || dt >= maxGapS
    }
}

// MARK: - Auto start / stop

/// Starts a ride when the scooter is clearly moving and suggests finishing it after a long stop.
public struct AutoRideDetector {
    public enum Event: Equatable { case none, start, stop }

    /// Moving at least this fast…
    public var startKmh = 6.0
    /// …for this long starts a ride.
    public var startAfterS = 8.0
    /// Slower than this counts as stopped…
    public var stoppedKmh = 2.0
    /// …and stopped this long ends the ride.
    public var stopAfterS = 300.0

    private var movingSince: Double?
    private var stoppedSince: Double?
    public private(set) var recording = false

    public init() {}

    /// Feed the current speed (km/h) at time `t` (seconds). Returns `.start` or `.stop` once, when it happens.
    public mutating func update(speedKmh: Double, at t: Double) -> Event {
        if speedKmh >= startKmh { if movingSince == nil { movingSince = t } } else { movingSince = nil }
        if speedKmh < stoppedKmh { if stoppedSince == nil { stoppedSince = t } } else { stoppedSince = nil }
        if !recording, let since = movingSince, t - since >= startAfterS {
            recording = true; stoppedSince = nil
            return .start
        }
        if recording, let since = stoppedSince, t - since >= stopAfterS {
            recording = false; movingSince = nil
            return .stop
        }
        return .none
    }

    /// Keep in step when the rider starts or finishes a ride by hand.
    public mutating func setRecording(_ on: Bool) {
        recording = on; movingSince = nil; stoppedSince = nil
    }
}

// MARK: - Analysis

/// One split (each mile or kilometre).
public struct RideSplit: Equatable {
    public var index: Int
    public var distanceKm: Double
    public var durationS: Double
    public var avgKmh: Double
    public var elevationDeltaM: Double?
    public var energyWh: Double?
}

/// One point of a chart series.
public struct RideSeriesPoint: Equatable {
    public var distanceKm: Double
    public var elapsedS: Double
    public var speedKmh: Double
    public var altM: Double?
    public var batteryPct: Int?
    public var powerW: Double?
}

/// A stop of at least `RideAnalysis.minStopS`.
public struct RideStop: Equatable {
    public var point: GeoPoint
    public var startT: Double
    public var durationS: Double
}

/// Everything the ride screens show, computed once from a track.
public struct RideAnalysis {
    public static let movingKmh = 2.0
    public static let minStopS = 20.0
    /// Gaps longer than this between two kept points don't count as moving time or energy.
    static let maxIntervalS = 30.0

    public let track: RideTrack
    public let points: [GeoPoint]
    /// Distance from the start to each sample, km (pause gaps aren't counted).
    public let cumulativeKm: [Double]
    /// Smoothed speed at each sample, km/h.
    public let speedKmh: [Double]

    public let distanceKm: Double
    /// From the first to the last sample, minus paused time.
    public let elapsedS: Double
    public let movingS: Double
    public let avgMovingKmh: Double
    public let maxKmh: Double
    /// Index of the sample where the top speed happened.
    public let maxIndex: Int?
    public let stops: [RideStop]

    public let elevationGainM: Double?
    public let elevationLossM: Double?
    public let minAltM: Double?
    public let maxAltM: Double?

    public let energyWh: Double?
    public let regenWh: Double?
    public let avgPowerW: Double?
    public let peakPowerW: Double?
    public let batteryStart: Int?
    public let batteryEnd: Int?
    public let maxTempC: Double?

    /// Speeds the map's colour scale runs between (robust to a stray spike).
    public let scaleLowKmh: Double
    public let scaleHighKmh: Double

    public init(_ track: RideTrack) {
        self.track = track
        let s = track.samples
        points = s.map(\.point)

        // Distance, not bridging pauses.
        var cum = [Double](repeating: 0, count: s.count)
        for i in s.indices.dropFirst() {
            let step = s[i].seg == s[i - 1].seg ? Geo.distanceM(s[i - 1].point, s[i].point) / 1000 : 0
            cum[i] = cum[i - 1] + step
        }
        cumulativeKm = cum
        distanceKm = cum.last ?? 0

        // Speed: the GPS's measured speed, else the scooter's, else what the distance and time imply; then
        // a median-of-3 (drops single spikes) and a short moving average (smooths the colour bands).
        var raw = [Double](repeating: 0, count: s.count)
        for i in s.indices {
            if let g = s[i].gpsKmh { raw[i] = g }
            else if let sc = s[i].scooterKmh { raw[i] = sc }
            else if i > 0, s[i].seg == s[i - 1].seg, s[i].t > s[i - 1].t {
                raw[i] = (cum[i] - cum[i - 1]) / ((s[i].t - s[i - 1].t) / 3600)
            }
        }
        speedKmh = RideAnalysis.smooth(raw)

        // Moving time, top speed, stops.
        var moving = 0.0, top = 0.0, topAt: Int? = nil
        var stopList: [RideStop] = []
        var stopStart: Int? = nil
        for i in s.indices {
            if speedKmh[i] > top { top = speedKmh[i]; topAt = i }
            let stopped = speedKmh[i] < RideAnalysis.movingKmh
            if i > 0, s[i].seg == s[i - 1].seg {
                let dt = s[i].t - s[i - 1].t
                if dt > 0, dt <= RideAnalysis.maxIntervalS,
                   (speedKmh[i] + speedKmh[i - 1]) / 2 >= RideAnalysis.movingKmh { moving += dt }
            }
            if stopped, stopStart == nil { stopStart = i }
            if (!stopped || i == s.count - 1 || (i + 1 < s.count && s[i + 1].seg != s[i].seg)), let st = stopStart {
                let end = stopped ? i : i - 1
                let dur = s[max(end, st)].t - s[st].t
                // A stop counts between moving stretches, not at the very start or end of the ride.
                if dur >= RideAnalysis.minStopS, st > 0, end < s.count - 1 {
                    stopList.append(RideStop(point: s[st].point, startT: s[st].t, durationS: dur))
                }
                stopStart = nil
            }
        }
        movingS = moving
        maxKmh = top
        maxIndex = topAt
        stops = stopList
        avgMovingKmh = moving > 0 ? distanceKm / (moving / 3600) : 0
        let span = (s.last?.t ?? track.startedAt) - (s.first?.t ?? track.startedAt)
        elapsedS = max(0, span - track.pausedSeconds)

        // Elevation: a light moving average, then only count changes past a 3 m deadband (GPS altitude is
        // noisy; counting every wiggle would invent hundreds of metres of climbing).
        let alts = s.compactMap(\.altM)
        if alts.count >= 2 {
            let sm = RideAnalysis.movingAverage(alts, radius: 2)
            var gain = 0.0, loss = 0.0, ref = sm[0]
            for a in sm.dropFirst() {
                if a - ref >= 3 { gain += a - ref; ref = a } else if ref - a >= 3 { loss += ref - a; ref = a }
            }
            elevationGainM = gain; elevationLossM = loss
            minAltM = sm.min(); maxAltM = sm.max()
        } else {
            elevationGainM = nil; elevationLossM = nil; minAltM = nil; maxAltM = nil
        }

        // Energy from voltage x current (trapezoids), drawing and regen kept apart.
        var used = 0.0, regen = 0.0, any = false, peak: Double? = nil, powerTime = 0.0, powerSum = 0.0
        for i in s.indices {
            if let p = s[i].powerW { peak = max(peak ?? p, p) }
            guard i > 0, s[i].seg == s[i - 1].seg, let p0 = s[i - 1].powerW, let p1 = s[i].powerW else { continue }
            let dt = s[i].t - s[i - 1].t
            guard dt > 0, dt <= RideAnalysis.maxIntervalS else { continue }
            any = true
            let wh = (p0 + p1) / 2 * dt / 3600
            if wh >= 0 { used += wh } else { regen += -wh }
            if (speedKmh[i] + speedKmh[i - 1]) / 2 >= RideAnalysis.movingKmh { powerSum += (p0 + p1) / 2 * dt; powerTime += dt }
        }
        energyWh = any ? used : nil
        regenWh = any ? regen : nil
        avgPowerW = powerTime > 0 ? powerSum / powerTime : nil
        peakPowerW = peak
        batteryStart = s.first(where: { $0.batteryPct != nil })?.batteryPct
        batteryEnd = s.last(where: { $0.batteryPct != nil })?.batteryPct
        maxTempC = s.compactMap(\.tempC).max()

        // Colour scale: 5th to 95th percentile of moving speeds, at least 8 km/h wide.
        let movingSpeeds = speedKmh.filter { $0 >= RideAnalysis.movingKmh }.sorted()
        if movingSpeeds.isEmpty {
            scaleLowKmh = 0; scaleHighKmh = 20
        } else {
            let lo = RideAnalysis.percentile(movingSpeeds, 0.05), hi = RideAnalysis.percentile(movingSpeeds, 0.95)
            if hi - lo < 8 { let mid = (hi + lo) / 2; scaleLowKmh = max(0, mid - 4); scaleHighKmh = scaleLowKmh + 8 }
            else { scaleLowKmh = lo; scaleHighKmh = hi }
        }
    }

    // MARK: Derived figures

    /// Net energy per km, Wh/km (nil without power readings or distance).
    public var whPerKm: Double? {
        guard let e = energyWh, distanceKm > 0.05 else { return nil }
        return (e - (regenWh ?? 0)) / distanceKm
    }

    public var batteryUsedPct: Int? {
        guard let a = batteryStart, let b = batteryEnd else { return nil }
        return a - b
    }

    /// Where `kmh` falls on the colour scale, 0 (slow) to 1 (fast).
    public func colorFraction(_ kmh: Double) -> Double {
        let span = scaleHighKmh - scaleLowKmh
        guard span > 0 else { return 0 }
        return min(1, max(0, (kmh - scaleLowKmh) / span))
    }

    /// Colour-scale position for every sample, for drawing the route.
    public var colorFractions: [Double] { speedKmh.map(colorFraction) }

    /// Moving time spent in each speed band. `edgesKmh` are the band boundaries in ascending order; the
    /// result has `edgesKmh.count + 1` entries (below the first edge … above the last).
    public func timeInSpeedBands(edgesKmh: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: edgesKmh.count + 1)
        let s = track.samples
        for i in s.indices.dropFirst() where s[i].seg == s[i - 1].seg {
            let dt = s[i].t - s[i - 1].t
            guard dt > 0, dt <= RideAnalysis.maxIntervalS else { continue }
            let v = (speedKmh[i] + speedKmh[i - 1]) / 2
            guard v >= RideAnalysis.movingKmh else { continue }
            let band = edgesKmh.firstIndex(where: { v < $0 }) ?? edgesKmh.count
            out[band] += dt
        }
        return out
    }

    /// Splits every `everyKm` (1 for kilometres, 1.609344 for miles), with a final partial split if it's at
    /// least a tenth of a split long.
    public func splits(everyKm: Double) -> [RideSplit] {
        let s = track.samples
        guard s.count >= 2, everyKm > 0 else { return [] }
        var result: [RideSplit] = []
        var startIdx = 0
        var next = everyKm
        func make(_ a: Int, _ b: Int, _ idx: Int) -> RideSplit {
            var dur = 0.0, energy = 0.0, hasEnergy = false
            for i in (a + 1)...b where s[i].seg == s[i - 1].seg {
                let dt = s[i].t - s[i - 1].t
                guard dt > 0, dt <= RideAnalysis.maxIntervalS else { continue }
                dur += dt
                if let p0 = s[i - 1].powerW, let p1 = s[i].powerW { energy += (p0 + p1) / 2 * dt / 3600; hasEnergy = true }
            }
            let dist = cumulativeKm[b] - cumulativeKm[a]
            var elev: Double? = nil
            if let a0 = s[a...b].first(where: { $0.altM != nil })?.altM, let a1 = s[a...b].last(where: { $0.altM != nil })?.altM {
                elev = a1 - a0
            }
            return RideSplit(index: idx, distanceKm: dist, durationS: dur,
                             avgKmh: dur > 0 ? dist / (dur / 3600) : 0, elevationDeltaM: elev,
                             energyWh: hasEnergy ? energy : nil)
        }
        for i in s.indices.dropFirst() where cumulativeKm[i] >= next {
            result.append(make(startIdx, i, result.count + 1))
            startIdx = i
            next += everyKm
        }
        if startIdx < s.count - 1, distanceKm - cumulativeKm[startIdx] >= everyKm * 0.1 {
            result.append(make(startIdx, s.count - 1, result.count + 1))
        }
        return result
    }

    /// Up to `maxPoints` evenly spread points for charts.
    public func series(maxPoints: Int = 240) -> [RideSeriesPoint] {
        let s = track.samples
        guard !s.isEmpty else { return [] }
        let stride = max(1, Int((Double(s.count) / Double(max(1, maxPoints))).rounded(.up)))
        var out: [RideSeriesPoint] = []
        var paused = 0.0
        var i = 0
        while i < s.count {
            if i > 0, s[i].seg != s[i - 1].seg { paused += s[i].t - s[i - 1].t }
            out.append(RideSeriesPoint(distanceKm: cumulativeKm[i], elapsedS: s[i].t - s[0].t - paused,
                                       speedKmh: speedKmh[i], altM: s[i].altM, batteryPct: s[i].batteryPct,
                                       powerW: s[i].powerW))
            let nextI = min(i + stride, s.count - 1)
            if nextI == i { break }
            // Account for pauses skipped over by the stride.
            for j in (i + 1)..<nextI where s[j].seg != s[j - 1].seg { paused += s[j].t - s[j - 1].t }
            i = nextI
        }
        return out
    }

    // MARK: Export

    /// The ride as GPX 1.1 (one track segment per recording segment), with speed and battery as extensions.
    public func gpx(title: String) -> String {
        var x = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        x += "<gpx version=\"1.1\" creator=\"Cruisr\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        x += "  <metadata><name>\(RideAnalysis.escape(title))</name><time>\(RideAnalysis.iso8601(track.startedAt))</time></metadata>\n"
        x += "  <trk>\n    <name>\(RideAnalysis.escape(title))</name>\n"
        var seg: Int? = nil
        for (i, p) in track.samples.enumerated() {
            if p.seg != seg {
                if seg != nil { x += "    </trkseg>\n" }
                x += "    <trkseg>\n"
                seg = p.seg
            }
            x += "      <trkpt lat=\"\(RideAnalysis.fixed(p.lat, 7))\" lon=\"\(RideAnalysis.fixed(p.lon, 7))\">"
            if let a = p.altM { x += "<ele>\(RideAnalysis.fixed(a, 1))</ele>" }
            x += "<time>\(RideAnalysis.iso8601(p.t))</time>"
            x += "<extensions><speed>\(RideAnalysis.fixed(speedKmh[i] / 3.6, 2))</speed>"
            if let b = p.batteryPct { x += "<battery>\(b)</battery>" }
            x += "</extensions></trkpt>\n"
        }
        if seg != nil { x += "    </trkseg>\n" }
        x += "  </trk>\n</gpx>\n"
        return x
    }

    // MARK: Helpers

    static func smooth(_ v: [Double]) -> [Double] {
        guard v.count >= 3 else { return v }
        var med = v
        for i in 1..<(v.count - 1) {
            let a = v[i - 1], b = v[i], c = v[i + 1]
            med[i] = max(min(a, b), min(max(a, b), c))
        }
        return movingAverage(med, radius: 1)
    }

    static func movingAverage(_ v: [Double], radius: Int) -> [Double] {
        guard radius > 0, v.count > 1 else { return v }
        return v.indices.map { i in
            let lo = max(0, i - radius), hi = min(v.count - 1, i + radius)
            var sum = 0.0
            for j in lo...hi { sum += v[j] }
            return sum / Double(hi - lo + 1)
        }
    }

    static func percentile(_ sorted: [Double], _ q: Double) -> Double {
        guard !sorted.isEmpty else { return 0 }
        let pos = q * Double(sorted.count - 1)
        let lo = Int(pos), hi = min(sorted.count - 1, lo + 1)
        return sorted[lo] + (sorted[hi] - sorted[lo]) * (pos - Double(lo))
    }

    static func escape(_ s: String) -> String {
        var o = ""
        for c in s {
            switch c {
            case "&": o += "&amp;"
            case "<": o += "&lt;"
            case ">": o += "&gt;"
            case "\"": o += "&quot;"
            default: o.append(c)
            }
        }
        return o
    }

    /// Fixed-point formatting without Foundation.
    static func fixed(_ v: Double, _ decimals: Int) -> String {
        let scale = pow(10, Double(decimals))
        let r = (abs(v) * scale).rounded()
        let whole = Int(r / scale)
        var frac = String(Int(r.truncatingRemainder(dividingBy: scale)))
        while frac.count < decimals { frac = "0" + frac }
        let sign = v < 0 && r != 0 ? "-" : ""
        return decimals == 0 ? "\(sign)\(whole)" : "\(sign)\(whole).\(frac)"
    }

    /// "2026-12-02T23:10:05Z" from seconds since 1970, without Foundation.
    static func iso8601(_ t: Double) -> String {
        let secs = Int(t.rounded(.down))
        let days = secs >= 0 ? secs / 86_400 : (secs - 86_399) / 86_400
        let rem = secs - days * 86_400
        // Civil date from days since 1970 (Howard Hinnant's algorithm).
        let z = days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }
        return "\(y)-\(two(m))-\(two(d))T\(two(rem / 3600)):\(two((rem % 3600) / 60)):\(two(rem % 60))Z"
    }
}

// MARK: - Sample ride (demo mode and previews)

public enum SampleRide {
    /// A believable 20-minute loop with speed changes, a climb, two stops and battery/power readings, laid out
    /// around `center`. Used by demo mode so the ride screens have something to show.
    public static func make(center: GeoPoint = GeoPoint(lat: 37.3349, lon: -122.0090), startedAt: Double,
                            scooterName: String = "UT5 MAX", modelID: Int = 25382) -> RideTrack {
        var samples: [RideSample] = []
        let n = 600
        var t = startedAt
        var battery = 82.0
        var dist = 0.0
        for i in 0..<n {
            let f = Double(i) / Double(n)
            // A lumpy loop ~1.6 km across.
            let ang = f * 2 * .pi
            let r = 0.0075 * (1 + 0.25 * sin(3 * ang) + 0.1 * cos(5 * ang))
            let lat = center.lat + r * cos(ang)
            let lon = center.lon + r * 1.25 * sin(ang)
            // Speed profile: cruise, a fast stretch, a climb, two stops.
            var kmh = 22 + 6 * sin(ang * 2) + (f > 0.3 && f < 0.42 ? 15 : 0) - (f > 0.6 && f < 0.72 ? 8 : 0)
            if (f > 0.18 && f < 0.205) || (f > 0.8 && f < 0.83) { kmh = 0 }
            if i < 5 { kmh = Double(i) * 3 }
            let alt = 40 + 18 * sin(ang - 0.7) + (f > 0.6 && f < 0.72 ? (f - 0.6) * 120 : 0)
            let current = kmh == 0 ? 0.3 : (kmh / 35) * 14 + (f > 0.6 && f < 0.72 ? 6 : 0) - (f > 0.45 && f < 0.5 ? 9 : 0)
            let volts = 44 + battery * 0.106
            if i > 0 {
                let prev = samples[i - 1]
                dist += Geo.distanceM(prev.point, GeoPoint(lat: lat, lon: lon))
            }
            battery -= max(0, current) * volts * 2 / 3600 / 5.5
            samples.append(RideSample(t: t, lat: lat, lon: lon, altM: alt, accM: 5, gpsKmh: kmh, scooterKmh: kmh,
                                      batteryPct: Int(battery.rounded()), voltage: volts, current: current,
                                      tempC: 24 + f * 9))
            t += 2
        }
        var track = RideTrack(id: "sample-\(Int(startedAt))", scooterName: scooterName, modelID: modelID,
                              startedAt: startedAt, samples: samples)
        track.endedAt = t
        track.odometerStartKm = 1_284.6
        track.odometerEndKm = 1_284.6 + dist / 1000
        track.startPlace = "Sample loop"
        return track
    }
}
