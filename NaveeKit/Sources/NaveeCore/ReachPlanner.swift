// "How far can I get from here?" — a reach shape around the rider for the Navigate map.
//
// No routing engine can tell us road-by-road reach on the device, so this casts rays: a fan of straight
// lines out from the rider, each sampled for terrain height. Along each ray the energy model (weight,
// speed, hills, wind, cold pack, the rider's learned factor) is run as if the ride followed roads that are
// `roadFactor` times longer than the straight line, which is the typical detour of a street network. The
// result is a lopsided shape: shorter into the wind and uphill, longer downwind and downhill.
//
// Two shapes come out of the same rays:
//  - one way: how far you can go before the pack reaches the reserve;
//  - round trip: how far you can go and still ride back to where you are before reaching the reserve.
//
// Everything is an estimate; the route preview (real roads, real terrain) is the actual check.

#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

extension Geo {
    /// The point `distanceM` from `a` along the initial bearing `bearingDeg` (degrees true).
    public static func destination(_ a: GeoPoint, bearingDeg: Double, distanceM: Double) -> GeoPoint {
        let δ = distanceM / earthRadiusM
        let θ = bearingDeg * .pi / 180
        let φ1 = a.lat * .pi / 180, λ1 = a.lon * .pi / 180
        let sinφ2 = sin(φ1) * cos(δ) + cos(φ1) * sin(δ) * cos(θ)
        let φ2 = asin(max(-1, min(1, sinφ2)))
        let y: Double = sin(θ) * sin(δ) * cos(φ1)
        let x: Double = cos(δ) - sin(φ1) * sinφ2
        let λ2 = λ1 + atan2(y, x)
        var lon = λ2 * 180 / .pi
        lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return GeoPoint(lat: φ2 * 180 / .pi, lon: lon)
    }
}

/// The sample points the reach shape is built on: `rays` evenly spaced bearings (ray 0 points north),
/// each sampled every `spacingM` (straight-line) out to `samplesPerRay × spacingM`.
public struct ReachGrid: Equatable {
    public let origin: GeoPoint
    public let rays: Int
    public let samplesPerRay: Int
    public let spacingM: Double
    /// `elevationsM[ray][k]`, k = 0…samplesPerRay (k = 0 is the origin). nil = treat as flat.
    public private(set) var elevationsM: [[Double]]?

    public init(origin: GeoPoint, radiusM: Double, rays: Int = 24, samplesPerRay: Int = 16) {
        self.origin = origin
        self.rays = max(8, rays)
        self.samplesPerRay = max(2, samplesPerRay)
        self.spacingM = max(50, radiusM) / Double(self.samplesPerRay)
    }

    public var radiusM: Double { spacingM * Double(samplesPerRay) }

    public func bearingDeg(ray: Int) -> Double { Double(ray) * 360 / Double(rays) }

    public func point(ray: Int, k: Int) -> GeoPoint {
        k == 0 ? origin : Geo.destination(origin, bearingDeg: bearingDeg(ray: ray), distanceM: Double(k) * spacingM)
    }

    /// Points to look up terrain for: the origin, then samples 1…samplesPerRay of each ray in turn.
    public var samplePoints: [GeoPoint] {
        var pts = [origin]
        for r in 0..<rays { for k in 1...samplesPerRay { pts.append(point(ray: r, k: k)) } }
        return pts
    }

    /// Fill in terrain from a flat list matching `samplePoints` (anything else, or nil, means flat).
    public mutating func setElevations(_ flat: [Double]?) {
        guard let flat, flat.count == 1 + rays * samplesPerRay else { elevationsM = nil; return }
        elevationsM = (0..<rays).map { r in [flat[0]] + Array(flat[(1 + r * samplesPerRay)...(r * samplesPerRay + samplesPerRay)]) }
    }

    /// Whether this grid still fits a rider now at `p` (moved less than `toleranceM`).
    public func covers(_ p: GeoPoint, toleranceM: Double = 1500) -> Bool { Geo.distanceM(origin, p) <= toleranceM }
}

public enum ReachStatus: Equatable {
    /// There and back above the reserve.
    case roundTrip
    /// There above the reserve, but not back.
    case oneWay
    /// The reserve is hit before getting there.
    case outOfRange
}

public struct ReachEstimate: Equatable {
    /// Straight-line distance, m.
    public var distanceM: Double
    /// Battery % on arrival (can be negative = would run flat).
    public var arrivalPercent: Double
    /// Battery % back at the start after riding there and back.
    public var roundTripPercent: Double
    public var status: ReachStatus
}

/// The computed reach around one origin for one battery level.
public struct ReachMap: Equatable {
    public let origin: GeoPoint
    public let bearingsDeg: [Double]
    /// Straight-line distance along each ray at which the reserve is reached, riding one way.
    public let oneWayRadiusM: [Double]
    /// Straight-line distance along each ray you can ride out to and still get back above the reserve.
    public let roundTripRadiusM: [Double]
    public let percent: Double
    public let reservePercent: Double
    /// Whether terrain was included (false = flat-ground estimate).
    public let hasTerrain: Bool

    let spacingM: Double
    let fullWh: Double
    /// Cumulative Wh riding out to sample k, per ray; and riding back to the origin from sample k.
    let outWh: [[Double]]
    let backWh: [[Double]]
    /// Wh per straight-line metre past the last sample (flat), out and back, per ray.
    let outPerM: [Double]
    let backPerM: [Double]

    /// Closed outline for drawing (first point not repeated). `subdivisions` points per gap between rays,
    /// with the radius interpolated, so 24 rays still draw a smooth shape.
    public func polygon(roundTrip: Bool, subdivisions: Int = 4) -> [GeoPoint] {
        let radii = roundTrip ? roundTripRadiusM : oneWayRadiusM
        let n = radii.count, steps = max(1, subdivisions)
        guard n > 0, radii.contains(where: { $0 > 0 }) else { return [] }
        var pts: [GeoPoint] = []
        for j in 0..<n {
            let a = radii[j], b = radii[(j + 1) % n]
            for s in 0..<steps {
                let t = Double(s) / Double(steps)
                let bearing = (Double(j) + t) * 360 / Double(n)
                pts.append(Geo.destination(origin, bearingDeg: bearing, distanceM: a + (b - a) * t))
            }
        }
        return pts
    }

    /// Shortest and longest one-way (or round-trip) reach in any direction, m.
    public func span(roundTrip: Bool) -> (min: Double, max: Double) {
        let r = roundTrip ? roundTripRadiusM : oneWayRadiusM
        return (r.min() ?? 0, r.max() ?? 0)
    }

    /// Rough battery estimate for riding to `p` (and back), blending the two rays either side of it.
    public func estimate(to p: GeoPoint) -> ReachEstimate {
        let d = Geo.distanceM(origin, p)
        let n = bearingsDeg.count
        let pos = Geo.bearingDeg(origin, p) / (360 / Double(n))
        let j0 = Int(pos.rounded(.down)) % n, j1 = (j0 + 1) % n
        let t = pos - pos.rounded(.down)
        let out = lerp(cumulative(outWh[j0], outPerM[j0], d), cumulative(outWh[j1], outPerM[j1], d), t)
        let back = lerp(cumulative(backWh[j0], backPerM[j0], d), cumulative(backWh[j1], backPerM[j1], d), t)
        let arrive = percent - out / fullWh * 100
        let round = percent - (out + back) / fullWh * 100
        let status: ReachStatus = round >= reservePercent ? .roundTrip : arrive >= reservePercent ? .oneWay : .outOfRange
        return ReachEstimate(distanceM: d, arrivalPercent: arrive, roundTripPercent: round, status: status)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// Wh at straight-line distance d along a ray, linear between samples, flat past the last one.
    private func cumulative(_ wh: [Double], _ perM: Double, _ d: Double) -> Double {
        let last = wh.count - 1
        let pos = d / spacingM
        if pos >= Double(last) { return wh[last] + (d - Double(last) * spacingM) * perM }
        let k = Int(pos), t = pos - Double(k)
        return wh[k] + (wh[k + 1] - wh[k]) * t
    }
}

public struct ReachPlanner {
    public var model: EnergyModel
    public var reservePercent: Double
    /// Road distance ÷ straight-line distance. City street networks run about 1.2–1.4.
    public var roadFactor: Double

    public init(model: EnergyModel, reservePercent: Double = 5, roadFactor: Double = 1.3) {
        self.model = model; self.reservePercent = reservePercent; self.roadFactor = roadFactor
    }

    /// How far out to sample terrain so a full pack still fits inside the grid (with room for downhill and
    /// tailwind), straight-line metres, clamped to 2–80 km.
    public func gridRadiusM(pack: PackState, cruiseKmh: Double) -> Double {
        var full = pack; full.percent = 100
        let perKm = max(0.5, model.flatWhPerKm(speedKmh: cruiseKmh))
        let roadM = model.availableWh(full, reservePercent: 0) / perKm * 1000
        return min(80_000, max(2_000, roadM / roadFactor * 1.25))
    }

    public func reach(grid: ReachGrid, pack: PackState, cruiseKmh: Double, weather: RideWeather = .calm) -> ReachMap {
        let full = model.fullPackUsableWh(pack)
        let avail = max(0, (pack.percent - reservePercent) / 100 * full)
        let roadM = grid.spacingM * roadFactor
        var bearings: [Double] = [], oneWay: [Double] = [], round: [Double] = []
        var outs: [[Double]] = [], backs: [[Double]] = [], outPer: [Double] = [], backPer: [Double] = []

        for r in 0..<grid.rays {
            let b = grid.bearingDeg(ray: r)
            let rev = (b + 180).truncatingRemainder(dividingBy: 360)
            var out = [0.0], back = [0.0]
            for k in 1...grid.samplesPerRay {
                let climb = grid.elevationsM.map { $0[r][k] - $0[r][k - 1] } ?? 0
                out.append(out[k - 1] + model.predictedWh(lengthM: roadM, climbM: climb, speedKmh: cruiseKmh,
                                                           bearingDeg: b, weather: weather))
                back.append(back[k - 1] + model.predictedWh(lengthM: roadM, climbM: -climb, speedKmh: cruiseKmh,
                                                             bearingDeg: rev, weather: weather))
            }
            let po = max(0.001, model.predictedWh(lengthM: roadFactor * 1000, climbM: 0, speedKmh: cruiseKmh,
                                                  bearingDeg: b, weather: weather) / 1000)
            let pb = max(0.001, model.predictedWh(lengthM: roadFactor * 1000, climbM: 0, speedKmh: cruiseKmh,
                                                  bearingDeg: rev, weather: weather) / 1000)
            let total = zip(out, back).map { $0 + $1 }
            bearings.append(b)
            oneWay.append(Self.crossing(out, perM: po, budget: avail, spacingM: grid.spacingM))
            round.append(Self.crossing(total, perM: po + pb, budget: avail, spacingM: grid.spacingM))
            outs.append(out); backs.append(back); outPer.append(po); backPer.append(pb)
        }
        return ReachMap(origin: grid.origin, bearingsDeg: bearings, oneWayRadiusM: oneWay, roundTripRadiusM: round,
                        percent: pack.percent, reservePercent: reservePercent, hasTerrain: grid.elevationsM != nil,
                        spacingM: grid.spacingM, fullWh: full, outWh: outs, backWh: backs,
                        outPerM: outPer, backPerM: backPer)
    }

    /// First straight-line distance at which cumulative energy passes `budget` (linear between samples,
    /// flat past the last sample). Downhill stretches can make the cumulative dip; the first crossing wins,
    /// because the pack would already have hit the reserve there.
    static func crossing(_ wh: [Double], perM: Double, budget: Double, spacingM: Double) -> Double {
        guard budget > 0 else { return 0 }
        for k in 1..<wh.count where wh[k] > budget {
            let rise = wh[k] - wh[k - 1]
            let t = rise > 0 ? max(0, min(1, (budget - wh[k - 1]) / rise)) : 0
            return (Double(k - 1) + t) * spacingM
        }
        let last = wh.count - 1
        return Double(last) * spacingM + max(0, budget - wh[last]) / perM
    }
}
