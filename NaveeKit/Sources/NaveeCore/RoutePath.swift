// Route geometry for turn-by-turn: a polyline with cumulative distances, map-matching (snap a GPS fix onto
// the route and say how far along it is / how far off it is), resampling for elevation lookups, and the
// per-stretch elevation profile the energy model consumes. Pure Swift so it's unit-tested off-device.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public struct GeoPoint: Equatable, Codable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) { self.lat = lat; self.lon = lon }
}

public enum Geo {
    static let earthRadiusM = 6_371_008.8

    /// Great-circle distance, metres.
    public static func distanceM(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180
        let dφ = φ2 - φ1, dλ = (b.lon - a.lon) * .pi / 180
        let h = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * earthRadiusM * asin(min(1, h.squareRoot()))
    }

    /// Initial bearing a → b, degrees true (0 = north, 90 = east).
    public static func bearingDeg(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let φ1 = a.lat * .pi / 180, φ2 = b.lat * .pi / 180, dλ = (b.lon - a.lon) * .pi / 180
        let y = sin(dλ) * cos(φ2)
        let x = cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)
        let deg = atan2(y, x) * 180 / .pi
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }

    static func lerp(_ a: GeoPoint, _ b: GeoPoint, _ t: Double) -> GeoPoint {
        GeoPoint(lat: a.lat + (b.lat - a.lat) * t, lon: a.lon + (b.lon - a.lon) * t)
    }
}

/// Where a GPS fix lands on the route.
public struct RouteMatch: Equatable {
    /// Distance along the route from its start, metres.
    public var alongM: Double
    /// Perpendicular distance from the route, metres.
    public var offsetM: Double
}

public struct RoutePath {
    public let points: [GeoPoint]
    public let cumulativeM: [Double]
    public var lengthM: Double { cumulativeM.last ?? 0 }

    public init(points: [GeoPoint]) {
        // Drop consecutive duplicates — zero-length legs break projection.
        var pts: [GeoPoint] = []
        for p in points where pts.last.map({ Geo.distanceM($0, p) > 0.05 }) ?? true { pts.append(p) }
        self.points = pts
        var cum: [Double] = [0]
        for i in 1..<max(1, pts.count) { cum.append(cum[i - 1] + Geo.distanceM(pts[i - 1], pts[i])) }
        self.cumulativeM = pts.isEmpty ? [] : cum
    }

    /// The point `d` metres along the route (clamped to its ends).
    public func point(atDistance d: Double) -> GeoPoint? {
        guard let first = points.first else { return nil }
        if d <= 0 || points.count == 1 { return first }
        if d >= lengthM { return points.last }
        var lo = 0, hi = cumulativeM.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if cumulativeM[mid] <= d { lo = mid } else { hi = mid } }
        let leg = cumulativeM[hi] - cumulativeM[lo]
        return Geo.lerp(points[lo], points[hi], leg > 0 ? (d - cumulativeM[lo]) / leg : 0)
    }

    /// Direction of travel at `d` metres along the route.
    public func bearing(atDistance d: Double) -> Double? {
        guard points.count >= 2 else { return nil }
        let a = point(atDistance: max(0, d - 15)) ?? points[0]
        let b = point(atDistance: min(lengthM, d + 15)) ?? points[points.count - 1]
        return Geo.bearingDeg(a, b)
    }

    /// How sharply the route bends at `d` metres: degrees, positive = right (clockwise), negative = left.
    /// Compares the direction ~25 m before with ~25 m after. Nil near the ends or on a degenerate path.
    public func turnAngle(atDistance d: Double, span: Double = 25) -> Double? {
        guard points.count >= 2, d - span >= 0, d + span <= lengthM,
              let a0 = point(atDistance: d - span), let a1 = point(atDistance: d - 3),
              let b0 = point(atDistance: d + 3), let b1 = point(atDistance: d + span) else { return nil }
        let before = Geo.bearingDeg(a0, a1), after = Geo.bearingDeg(b0, b1)
        var delta = (after - before).truncatingRemainder(dividingBy: 360)
        if delta > 180 { delta -= 360 }
        if delta <= -180 { delta += 360 }
        return delta
    }

    /// Snap a fix to the route. Searches only a window around the last known position (`hintM`) so a route
    /// that doubles back on itself can't make the rider "jump" ahead or behind. Pass nil to search it all.
    public func match(_ p: GeoPoint, hintM: Double? = nil, behindM: Double = 60, aheadM: Double = 600) -> RouteMatch? {
        guard points.count >= 2 else { return points.first.map { RouteMatch(alongM: 0, offsetM: Geo.distanceM($0, p)) } }
        let lo = hintM.map { $0 - behindM } ?? -Double.infinity
        let hi = hintM.map { $0 + aheadM } ?? Double.infinity
        // Local flat projection (metres) centred on the fix — accurate to <0.1% over a few km.
        let mPerLat = 111_132.0, mPerLon = 111_320.0 * cos(p.lat * .pi / 180)
        func xy(_ q: GeoPoint) -> (Double, Double) { ((q.lon - p.lon) * mPerLon, (q.lat - p.lat) * mPerLat) }
        var best: RouteMatch?
        for i in 0..<(points.count - 1) {
            let s0 = cumulativeM[i], s1 = cumulativeM[i + 1]
            if s1 < lo || s0 > hi { continue }
            let (ax, ay) = xy(points[i]), (bx, by) = xy(points[i + 1])
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 0 ? max(0, min(1, -(ax * dx + ay * dy) / len2)) : 0
            let cx = ax + t * dx, cy = ay + t * dy
            let off = (cx * cx + cy * cy).squareRoot()
            if best == nil || off < best!.offsetM {
                best = RouteMatch(alongM: s0 + t * (s1 - s0), offsetM: off)
            }
        }
        return best
    }

    /// Evenly spaced sample distances for an elevation lookup: at least every `spacingM`, never more than
    /// `maxSamples`, always including both ends.
    public func sampleDistances(spacingM: Double = 75, maxSamples: Int = 300) -> [Double] {
        guard lengthM > 0 else { return [0] }
        let n = max(2, min(maxSamples, Int((lengthM / spacingM).rounded(.up)) + 1))
        return (0..<n).map { lengthM * Double($0) / Double(n - 1) }
    }
}

/// One stretch of road for the energy model.
public struct RouteSegment: Equatable {
    public var startM: Double
    public var lengthM: Double
    public var climbM: Double            // signed: negative = downhill
    public var bearingDeg: Double?
    public init(startM: Double, lengthM: Double, climbM: Double, bearingDeg: Double?) {
        self.startM = startM; self.lengthM = lengthM; self.climbM = climbM; self.bearingDeg = bearingDeg
    }
    public var endM: Double { startM + lengthM }
}

public enum RouteProfile {
    /// Build energy segments from sample distances and (optional) terrain elevations at those distances.
    /// Elevations are smoothed first: a 90 m DEM sampled along a street shows metre-scale noise that would
    /// otherwise read as constant up-and-down climbing and inflate the forecast.
    public static func segments(path: RoutePath, sampleDistances: [Double], elevationsM: [Double]?) -> [RouteSegment] {
        guard sampleDistances.count >= 2 else {
            return path.lengthM > 0 ? [RouteSegment(startM: 0, lengthM: path.lengthM, climbM: 0, bearingDeg: path.bearing(atDistance: 0))] : []
        }
        let elev = elevationsM.flatMap { $0.count == sampleDistances.count ? smooth($0) : nil }
        var out: [RouteSegment] = []
        for i in 1..<sampleDistances.count {
            let a = sampleDistances[i - 1], b = sampleDistances[i]
            guard b > a else { continue }
            let climb = elev.map { $0[i] - $0[i - 1] } ?? 0
            out.append(RouteSegment(startM: a, lengthM: b - a, climbM: climb, bearingDeg: path.bearing(atDistance: (a + b) / 2)))
        }
        return out
    }

    /// Centred moving average (window 5). Near the ends the window shrinks *symmetrically*, so a steady
    /// grade passes through unchanged and the route's true start/end heights are kept.
    static func smooth(_ e: [Double]) -> [Double] {
        return e.indices.map { i in
            let r = min(2, i, e.count - 1 - i)
            let lo = i - r, hi = i + r
            return e[lo...hi].reduce(0, +) / Double(hi - lo + 1)
        }
    }

    /// The same road ridden the other way (for "can I get back?").
    public static func reversed(_ segs: [RouteSegment]) -> [RouteSegment] {
        let total = segs.last?.endM ?? 0
        return segs.reversed().map {
            RouteSegment(startM: total - $0.endM, lengthM: $0.lengthM, climbM: -$0.climbM,
                         bearingDeg: $0.bearingDeg.map { ($0 + 180).truncatingRemainder(dividingBy: 360) })
        }
    }

    public static func totalClimbM(_ segs: [RouteSegment]) -> Double { segs.reduce(0) { $0 + max(0, $1.climbM) } }
}
