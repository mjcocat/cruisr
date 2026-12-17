// Multi-stop routes: Apple gives directions one leg at a time (start → stop 1 → … → destination). Each leg is
// planned on its own, then joined here into one route the guidance, energy model and map can treat like any
// other. Each leg's "you have arrived" becomes a "stop at …" waypoint, and only the last leg ends the ride.

/// One leg as planned: its geometry, its maneuvers (positions along this leg) and its energy segments.
public struct RouteLeg {
    public var points: [GeoPoint]
    public var steps: [NavStep]
    public var segments: [RouteSegment]
    public init(points: [GeoPoint], steps: [NavStep], segments: [RouteSegment]) {
        self.points = points; self.steps = steps; self.segments = segments
    }
}

/// Legs joined into one route.
public struct JoinedRoute {
    public var path: RoutePath
    public var steps: [NavStep]
    public var segments: [RouteSegment]
    /// Where along the joined route each stop (each leg end but the last) is, metres.
    public var stopAtM: [Double]
}

public enum RouteLegs {
    /// Join legs end to end. `stopNames[i]` names the end of leg i (one per leg but the last).
    public static func join(_ legs: [RouteLeg], stopNames: [String]) -> JoinedRoute {
        var points: [GeoPoint] = [], steps: [NavStep] = [], segments: [RouteSegment] = [], stopAt: [Double] = []
        var offset = 0.0
        for (k, leg) in legs.enumerated() {
            // Apple snaps each leg's ends to the nearest road, so one leg's end and the next one's start can be a
            // few metres apart. The joined line bridges that gap; count it so positions stay on the joined line.
            if let last = points.last, let first = leg.points.first { offset += Geo.distanceM(last, first) }
            points.append(contentsOf: leg.points)
            let length = RoutePath(points: leg.points).lengthM
            let isLast = k == legs.count - 1
            var legSteps = leg.steps.map { NavStep(instruction: $0.instruction, atM: $0.atM + offset, kind: $0.kind) }
            if !isLast {
                let name = k < stopNames.count && !stopNames[k].isEmpty ? stopNames[k] : "stop \(k + 1)"
                let stop = NavStep(instruction: "Stop at \(name)", atM: offset + length, kind: .waypoint)
                if legSteps.last?.kind == .arrive { legSteps[legSteps.count - 1] = stop } else { legSteps.append(stop) }
                stopAt.append(offset + length)
            }
            steps.append(contentsOf: legSteps)
            segments.append(contentsOf: leg.segments.map {
                RouteSegment(startM: $0.startM + offset, lengthM: $0.lengthM, climbM: $0.climbM, bearingDeg: $0.bearingDeg)
            })
            offset += length
        }
        return JoinedRoute(path: RoutePath(points: points), steps: steps, segments: segments, stopAtM: stopAt)
    }

    /// Where a new stop fits best among the existing ones: the position (0…stops.count) that adds the least
    /// straight-line detour between origin, the stops in order, and the destination.
    public static func bestInsertIndex(origin: GeoPoint, stops: [GeoPoint], destination: GeoPoint, new p: GeoPoint) -> Int {
        let chain = [origin] + stops + [destination]
        var best = stops.count, bestCost = Double.infinity
        for i in 0..<(chain.count - 1) {
            let a = chain[i], b = chain[i + 1]
            let cost = Geo.distanceM(a, p) + Geo.distanceM(p, b) - Geo.distanceM(a, b)
            if cost < bestCost - 1e-6 { bestCost = cost; best = i }
        }
        return best
    }
}
