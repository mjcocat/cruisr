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
    /// Where the ride actually is at the start and the end of each segment (count = crowM.count), for a real
    /// route. The reach point is drawn there, not along `bearingDeg`: a route aimed east from a lakeshore
    /// runs along the shore, and its reach belongs on the shore, not out over the water.
    public var points: [GeoPoint]?

    public init(bearingDeg: Double, segments: [RouteSegment], crowM: [Double], tailRoadFactor: Double,
                blocked: Bool = false, fromRoads: Bool = false, deadEnd: Bool = false, points: [GeoPoint]? = nil) {
        self.bearingDeg = bearingDeg; self.segments = segments; self.crowM = crowM
        self.tailRoadFactor = tailRoadFactor; self.blocked = blocked; self.fromRoads = fromRoads; self.deadEnd = deadEnd
        self.points = points?.count == crowM.count ? points : nil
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
        var pts = [path.point(atDistance: 0) ?? origin]
        for s in segments {
            let p = path.point(atDistance: s.endM) ?? pts.last!
            best = max(best, Geo.distanceM(origin, p))
            crow.append(best)
            pts.append(p)
        }
        let tail = best > 100 ? min(2.5, max(1, path.lengthM / best)) : 1.3
        return ReachProfile(bearingDeg: bearingDeg, segments: segments, crowM: crow, tailRoadFactor: tail,
                            fromRoads: true, points: pts)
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
    /// Whether every ray is still the straight-line estimate or only some have real roads yet: worth drawing
    /// as provisional.
    public var isProvisional: Bool { roadRays < bearingsDeg.count }
    /// Where each ray's reach ends on the map, one way and round trip (the rider's spot for a closed ray).
    public let oneWayPoints: [GeoPoint]
    public let roundTripPoints: [GeoPoint]
    /// Rays whose point lies on a real route (drawn as is; straight-line rays are joined with arcs).
    let rayFromRoads: [Bool]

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
        /// Where the real route is at each point (nil for a straight-line estimate).
        var points: [GeoPoint]? = nil
        /// Wh per metre of flat riding, for side streets off the route.
        var sidePerM: Double = 0
    }

    /// Wh available above the reserve.
    let budgetWh: Double

    /// Closed outline for drawing (first point not repeated): each ray's reach point, in order round the
    /// rider. Real-route points are used as they are; between two straight-line rays, `subdivisions` points
    /// per gap follow an arc so 24 rays still draw a smooth shape. A closed direction pulls the outline back
    /// to the rider, so the shape never spreads over water there.
    public func polygon(roundTrip: Bool, subdivisions: Int = 4) -> [GeoPoint] {
        let radii = roundTrip ? roundTripRadiusM : oneWayRadiusM
        let pts = roundTrip ? roundTripPoints : oneWayPoints
        let n = radii.count, steps = max(1, subdivisions)
        guard n > 0, radii.contains(where: { $0 > 0 }) else { return [] }
        struct V { var angle: Double; var point: GeoPoint; var road: Bool; var r: Double }
        let verts: [V] = (0..<n).map { j in
            guard radii[j] > 1 else { return V(angle: bearingsDeg[j], point: origin, road: true, r: 0) }
            let road = rayFromRoads[j]
            return V(angle: road ? Geo.bearingDeg(origin, pts[j]) : bearingsDeg[j], point: pts[j], road: road, r: radii[j])
        }.sorted { $0.angle < $1.angle }
        var out: [GeoPoint] = []
        for i in 0..<n {
            let a = verts[i], b = verts[(i + 1) % n]
            out.append(a.point)
            guard !a.road, !b.road else { continue }
            var span = b.angle - a.angle
            if span <= 0 { span += 360 }
            for s in 1..<steps {
                let t = Double(s) / Double(steps)
                out.append(Geo.destination(origin, bearingDeg: a.angle + span * t, distanceM: a.r + (b.r - a.r) * t))
            }
        }
        return out
    }

    /// Shortest and longest one-way (or round-trip) reach in any direction, m. Blocked directions (no road)
    /// don't count towards the shortest.
    /// A spot along a real route and how far around it is still in reach.
    public struct Disc: Equatable {
        public var point: GeoPoint
        public var radiusM: Double
    }

    /// The streets beside the routes. Joining 24 route ends misses places just off the road they share (on a
    /// chain of islands every route follows the one highway). Wherever a route still has charge to spare, the
    /// streets around it are in reach too: each point gets a disc as wide as that spare charge rides (with a
    /// detour factor for real streets), capped at `maxM`. Round trip needs to get back too, so half.
    public func corridor(roundTrip: Bool, maxM: Double = 800, detour: Double = 1.4) -> [Disc] {
        guard budgetWh > 0 else { return [] }
        var best: [String: Disc] = [:]
        for ray in rays where !ray.blocked {
            guard let pts = ray.points, pts.count == ray.outWh.count else { continue }
            for k in pts.indices {
                let spent = roundTrip ? ray.outWh[k] + ray.backWh[k] : ray.outWh[k]
                let left = budgetWh - spent
                if left <= 0 { break }
                let r = min(maxM, left / ray.sidePerM / detour / (roundTrip ? 2 : 1))
                guard r >= 40 else { continue }
                // Routes overlap (they all leave the same way); keep one disc per ~100 m cell, the widest.
                let key = "\(Int((pts[k].lat * 1000).rounded())):\(Int((pts[k].lon * 1000).rounded()))"
                if let old = best[key], old.radiusM >= r { continue }
                best[key] = Disc(point: pts[k], radiusM: r)
            }
        }
        return best.keys.sorted().compactMap { best[$0] }
    }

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
        var oneWayPts: [GeoPoint] = [], roundPts: [GeoPoint] = [], onRoads: [Bool] = []

        for pr in profiles {
            if pr.blocked {
                oneWay.append(0); round.append(0); oneWayPts.append(origin); roundPts.append(origin); onRoads.append(true)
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
            let ow = Self.crossingPosition(out, crow: pr.crowM, perM: po, budget: avail)
            let rt = Self.crossingPosition(total, crow: pr.crowM, perM: po + pb, budget: avail)
            oneWay.append(ow.crowM); round.append(rt.crowM)
            oneWayPts.append(Self.point(ow, profile: pr, origin: origin))
            roundPts.append(Self.point(rt, profile: pr, origin: origin))
            onRoads.append(pr.points != nil)
            let side = max(0.001, model.predictedWh(lengthM: 1000, climbM: 0, speedKmh: cruiseKmh, bearingDeg: nil,
                                                    weather: .calm) / 1000)
            rays.append(.init(crowM: pr.crowM, outWh: out, backWh: back, outPerM: po, backPerM: pb, blocked: false,
                              points: pr.points, sidePerM: side))
        }
        return ReachMap(origin: origin, bearingsDeg: profiles.map(\.bearingDeg), oneWayRadiusM: oneWay,
                        roundTripRadiusM: round, percent: pack.percent, reservePercent: reservePercent,
                        hasTerrain: hasTerrain, roadRays: profiles.filter(\.fromRoads).count,
                        oneWayPoints: oneWayPts, roundTripPoints: roundPts, rayFromRoads: onRoads, fullWh: full, rays: rays, budgetWh: avail)
    }

    /// Where along a ray the budget runs out: inside point k's segment (between k-1 and k, fraction t), or
    /// `beyondM` straight-line metres past the last point.
    struct Position { var k: Int; var t: Double; var beyondM: Double; var crowM: Double }

    static func crossingPosition(_ wh: [Double], crow: [Double], perM: Double, budget: Double) -> Position {
        guard budget > 0 else { return Position(k: 0, t: 0, beyondM: 0, crowM: 0) }
        for k in 1..<wh.count where wh[k] > budget {
            let rise = wh[k] - wh[k - 1]
            let t = rise > 0 ? max(0, min(1, (budget - wh[k - 1]) / rise)) : 0
            return Position(k: k, t: t, beyondM: 0, crowM: crow[k - 1] + (crow[k] - crow[k - 1]) * t)
        }
        let last = wh.count - 1
        let beyond = max(0, budget - wh[last]) / perM
        return Position(k: last, t: 1, beyondM: beyond, crowM: crow[last] + beyond)
    }

    /// The map point for a crossing: on the route itself for a real route (continuing straight on, away from
    /// the rider, past its end), along the ray's bearing for the straight-line estimate.
    static func point(_ pos: Position, profile pr: ReachProfile, origin: GeoPoint) -> GeoPoint {
        guard let pts = pr.points else { return Geo.destination(origin, bearingDeg: pr.bearingDeg, distanceM: pos.crowM) }
        if pos.crowM <= 0 || pos.k == 0 { return pts[0] }
        let a = pts[pos.k - 1], b = pts[pos.k]
        let onRoute = pos.beyondM > 0 ? pts[pos.k] : Geo.lerp(a, b, pos.t)
        guard pos.beyondM > 0 else { return onRoute }
        let away = Geo.distanceM(origin, onRoute) > 50 ? Geo.bearingDeg(origin, onRoute) : pr.bearingDeg
        return Geo.destination(onRoute, bearingDeg: away, distanceM: pos.beyondM)
    }

    /// Straight-line distance at which cumulative energy first passes `budget` (linear between points, flat
    /// past the last). Downhill stretches can make the cumulative dip; the first crossing wins, because the
    /// pack would already have hit the reserve there.
    static func crossing(_ wh: [Double], crow: [Double], perM: Double, budget: Double) -> Double {
        crossingPosition(wh, crow: crow, perM: perM, budget: budget).crowM
    }
}
