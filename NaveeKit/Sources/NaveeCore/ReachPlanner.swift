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

/// One direction's ride for the reach model.
public struct ReachProfile: Equatable {
    public var bearingDeg: Double
    /// The ride in order, starting at the rider.
    public var segments: [RouteSegment]
    /// Straight-line distance from the rider at the start of the ride and the end of each segment
    /// (count = segments + 1), never decreasing (a stretch that doubles back gains nothing).
    public var crowM: [Double]
    /// Road metres per straight-line metre to assume past the last segment.
    public var tailRoadFactor: Double
    /// No road leads this way (open water, closed land): nothing is reachable in this direction.
    public var blocked: Bool
    /// Built from a real route rather than the straight-line estimate.
    public var fromRoads: Bool
    /// The road stops here (a shoreline, the edge of a park): nothing is reachable past the last point.
    public var deadEnd: Bool

    public init(bearingDeg: Double, segments: [RouteSegment], crowM: [Double], tailRoadFactor: Double,
                blocked: Bool = false, fromRoads: Bool = false, deadEnd: Bool = false) {
        self.bearingDeg = bearingDeg; self.segments = segments; self.crowM = crowM
        self.tailRoadFactor = tailRoadFactor; self.blocked = blocked; self.fromRoads = fromRoads; self.deadEnd = deadEnd
    }

    public static func blocked(bearingDeg: Double) -> ReachProfile {
        ReachProfile(bearingDeg: bearingDeg, segments: [], crowM: [0], tailRoadFactor: 1, blocked: true, fromRoads: true)
    }

    /// The straight-line estimate for one ray of a terrain grid.
    public static func straightLine(grid: ReachGrid, ray r: Int, roadFactor: Double) -> ReachProfile {
        let b = grid.bearingDeg(ray: r)
        let road = grid.spacingM * roadFactor
        var segs: [RouteSegment] = [], crow = [0.0]
        for k in 1...grid.samplesPerRay {
            let climb = grid.elevationsM.map { $0[r][k] - $0[r][k - 1] } ?? 0
            segs.append(RouteSegment(startM: Double(k - 1) * road, lengthM: road, climbM: climb, bearingDeg: b))
            crow.append(Double(k) * grid.spacingM)
        }
        return ReachProfile(bearingDeg: b, segments: segs, crowM: crow, tailRoadFactor: roadFactor)
    }

    /// A real route heading out in direction `bearingDeg`, already cut into energy segments (with terrain).
    public static func road(origin: GeoPoint, bearingDeg: Double, path: RoutePath, segments: [RouteSegment]) -> ReachProfile {
        var crow = [0.0], best = 0.0
        for s in segments {
            if let p = path.point(atDistance: s.endM) { best = max(best, Geo.distanceM(origin, p)) }
            crow.append(best)
        }
        let tail = best > 100 ? min(2.5, max(1, path.lengthM / best)) : 1.3
        return ReachProfile(bearingDeg: bearingDeg, segments: segments, crowM: crow, tailRoadFactor: tail, fromRoads: true)
    }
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
    /// How many rays follow real roads (the rest are straight-line estimates).
    public let roadRays: Int

    let fullWh: Double
    let rays: [Ray]

    struct Ray: Equatable {
        var crowM: [Double]
        /// Cumulative Wh riding out to each point; and riding back to the rider from it.
        var outWh: [Double]
        var backWh: [Double]
        /// Wh per straight-line metre past the last point, out and back.
        var outPerM: Double
        var backPerM: Double
        var blocked: Bool
    }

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

    /// Shortest and longest one-way (or round-trip) reach in any direction, m. Blocked directions (no road)
    /// don't count towards the shortest.
    public func span(roundTrip: Bool) -> (min: Double, max: Double) {
        let r = roundTrip ? roundTripRadiusM : oneWayRadiusM
        let open = zip(r, rays).filter { !$0.1.blocked }.map { $0.0 }
        return (open.min() ?? 0, open.max() ?? 0)
    }

    /// Rough battery estimate for riding to `p` (and back), blending the two rays either side of it.
    public func estimate(to p: GeoPoint) -> ReachEstimate {
        let d = Geo.distanceM(origin, p)
        let n = rays.count
        let pos = Geo.bearingDeg(origin, p) / (360 / Double(n))
        let j0 = Int(pos.rounded(.down)) % n, j1 = (j0 + 1) % n
        let t = pos - pos.rounded(.down)
        let a = rays[j0], b = rays[j1]
        var out: Double, back: Double
        // Never blend across a blocked ray: use the open side (a place on a shoreline is still reachable).
        if a.blocked && b.blocked {
            out = .greatestFiniteMagnitude; back = 0
        } else if a.blocked || b.blocked {
            let r = a.blocked ? b : a
            out = Self.cumulative(r.outWh, r.crowM, r.outPerM, d); back = Self.cumulative(r.backWh, r.crowM, r.backPerM, d)
        } else {
            out = lerp(Self.cumulative(a.outWh, a.crowM, a.outPerM, d), Self.cumulative(b.outWh, b.crowM, b.outPerM, d), t)
            back = lerp(Self.cumulative(a.backWh, a.crowM, a.backPerM, d), Self.cumulative(b.backWh, b.crowM, b.backPerM, d), t)
        }
        let arrive = out >= .greatestFiniteMagnitude ? -100 : percent - out / fullWh * 100
        let round = out >= .greatestFiniteMagnitude ? -100 : percent - (out + back) / fullWh * 100
        let status: ReachStatus = round >= reservePercent ? .roundTrip : arrive >= reservePercent ? .oneWay : .outOfRange
        return ReachEstimate(distanceM: d, arrivalPercent: arrive, roundTripPercent: round, status: status)
    }

    private func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

    /// Wh at straight-line distance d along a ray: linear between points, flat past the last one.
    static func cumulative(_ wh: [Double], _ crow: [Double], _ perM: Double, _ d: Double) -> Double {
        guard d > 0 else { return 0 }
        let last = crow.count - 1
        if d >= crow[last] { return wh[last] + (d - crow[last]) * perM }
        var k = 1
        while k < last && crow[k] < d { k += 1 }
        let span = crow[k] - crow[k - 1]
        let t = span > 0 ? (d - crow[k - 1]) / span : 1
        return wh[k - 1] + (wh[k] - wh[k - 1]) * t
    }
}

public struct ReachPlanner {
    public var model: EnergyModel
    public var reservePercent: Double
    /// Road distance ÷ straight-line distance for the straight-line estimate. City streets run about 1.2–1.4.
    public var roadFactor: Double

    public init(model: EnergyModel, reservePercent: Double = 5, roadFactor: Double = 1.3) {
        self.model = model; self.reservePercent = reservePercent; self.roadFactor = roadFactor
    }

    /// How far out to sample terrain (and send route requests) so a full pack still fits, with room for
    /// downhill and tailwind. Straight-line metres, clamped to 2–80 km.
    public func gridRadiusM(pack: PackState, cruiseKmh: Double) -> Double {
        var full = pack; full.percent = 100
        let perKm = max(0.5, model.flatWhPerKm(speedKmh: cruiseKmh))
        let roadM = model.availableWh(full, reservePercent: 0) / perKm * 1000
        return min(80_000, max(2_000, roadM / roadFactor * 1.25))
    }

    /// The straight-line estimate from a terrain grid.
    public func reach(grid: ReachGrid, pack: PackState, cruiseKmh: Double, weather: RideWeather = .calm) -> ReachMap {
        let profiles = (0..<grid.rays).map { ReachProfile.straightLine(grid: grid, ray: $0, roadFactor: roadFactor) }
        return reach(origin: grid.origin, profiles: profiles, hasTerrain: grid.elevationsM != nil,
                     pack: pack, cruiseKmh: cruiseKmh, weather: weather)
    }

    /// Reach from one profile per ray (evenly spaced bearings, ray 0 = north), any mix of road and
    /// straight-line profiles.
    public func reach(origin: GeoPoint, profiles: [ReachProfile], hasTerrain: Bool, pack: PackState,
                      cruiseKmh: Double, weather: RideWeather = .calm) -> ReachMap {
        let full = model.fullPackUsableWh(pack)
        let avail = max(0, (pack.percent - reservePercent) / 100 * full)
        var oneWay: [Double] = [], round: [Double] = [], rays: [ReachMap.Ray] = []

        for pr in profiles {
            if pr.blocked {
                oneWay.append(0); round.append(0)
                rays.append(.init(crowM: [0], outWh: [0], backWh: [0], outPerM: 1e9, backPerM: 1e9, blocked: true))
                continue
            }
            var out = [0.0], back = [0.0]
            for s in pr.segments {
                let rev = s.bearingDeg.map { ($0 + 180).truncatingRemainder(dividingBy: 360) }
                out.append(out.last! + model.predictedWh(lengthM: s.lengthM, climbM: s.climbM, speedKmh: cruiseKmh,
                                                         bearingDeg: s.bearingDeg, weather: weather))
                back.append(back.last! + model.predictedWh(lengthM: s.lengthM, climbM: -s.climbM, speedKmh: cruiseKmh,
                                                           bearingDeg: rev, weather: weather))
            }
            let b = pr.bearingDeg, rb = (b + 180).truncatingRemainder(dividingBy: 360)
            let po = pr.deadEnd ? 1e9 : max(0.001, model.predictedWh(lengthM: pr.tailRoadFactor * 1000, climbM: 0, speedKmh: cruiseKmh,
                                                  bearingDeg: b, weather: weather) / 1000)
            let pb = pr.deadEnd ? 1e9 : max(0.001, model.predictedWh(lengthM: pr.tailRoadFactor * 1000, climbM: 0, speedKmh: cruiseKmh,
                                                  bearingDeg: rb, weather: weather) / 1000)
            let total = zip(out, back).map { $0 + $1 }
            oneWay.append(Self.crossing(out, crow: pr.crowM, perM: po, budget: avail))
            round.append(Self.crossing(total, crow: pr.crowM, perM: po + pb, budget: avail))
            rays.append(.init(crowM: pr.crowM, outWh: out, backWh: back, outPerM: po, backPerM: pb, blocked: false))
        }
        return ReachMap(origin: origin, bearingsDeg: profiles.map(\.bearingDeg), oneWayRadiusM: oneWay,
                        roundTripRadiusM: round, percent: pack.percent, reservePercent: reservePercent,
                        hasTerrain: hasTerrain, roadRays: profiles.filter(\.fromRoads).count, fullWh: full, rays: rays)
    }

    /// Straight-line distance at which cumulative energy first passes `budget` (linear between points, flat
    /// past the last). Downhill stretches can make the cumulative dip; the first crossing wins, because the
    /// pack would already have hit the reserve there.
    static func crossing(_ wh: [Double], crow: [Double], perM: Double, budget: Double) -> Double {
        guard budget > 0 else { return 0 }
        for k in 1..<wh.count where wh[k] > budget {
            let rise = wh[k] - wh[k - 1]
            let t = rise > 0 ? max(0, min(1, (budget - wh[k - 1]) / rise)) : 0
            return crow[k - 1] + (crow[k] - crow[k - 1]) * t
        }
        let last = wh.count - 1
        return crow[last] + max(0, budget - wh[last]) / perM
    }
}
