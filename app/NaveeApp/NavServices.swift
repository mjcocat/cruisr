import Foundation
import MapKit
import UIKit
import NaveeCore

/// A route ready to ride: Apple's geometry and steps, plus our elevation-aware energy segments.
struct PlannedRoute: Identifiable {
    let id = UUID()
    let destination: MKMapItem
    let polyline: MKPolyline
    let path: RoutePath
    let steps: [NavStep]
    let segments: [RouteSegment]
    let hasElevation: Bool
    let climbM: Double
    let isBikeRoute: Bool
    /// What the rider asked the route to prefer (bike paths, roads, footpaths).
    var preference: RoutePreference = .bikePaths
    /// Stops on the way to `destination`, in riding order, and where along the route each one is.
    var stops: [MKMapItem] = []
    var stopAtM: [Double] = []
    /// True when we picked a different route than Apple's first choice because it saves energy.
    var choseForEnergy = false
    /// True when "Fewer hills" picked a flatter alternative than Apple's first choice (on any leg).
    var choseForHills = false

    var name: String { destination.name ?? "Destination" }
    var destinationPoint: GeoPoint {
        let c = destination.placemark.coordinate
        return GeoPoint(lat: c.latitude, lon: c.longitude)
    }
}

/// What a planned route should prefer. Apple Maps decides the actual path; this picks which of its routing
/// modes we ask for.
enum RoutePreference: String, CaseIterable, Identifiable {
    /// Bike lanes, bike paths and trails (Apple's cycling directions, iOS 26+). Falls back to quiet roads
    /// where Apple has no cycling data or on older iOS.
    case bikePaths
    /// Streets, avoiding highways.
    case roads
    /// Footpaths, park paths and pedestrian ways (Apple's walking directions). Can include steps, and some
    /// paths don't allow scooters.
    case footpaths

    var id: String { rawValue }

    var label: String {
        switch self {
        case .bikePaths: return String(localized: "Bike paths")
        case .roads: return String(localized: "Roads")
        case .footpaths: return String(localized: "Paths & trails")
        }
    }

    var symbol: String {
        switch self {
        case .bikePaths: return "bicycle"
        case .roads: return "road.lanes"
        case .footpaths: return "figure.hiking"
        }
    }

    var detail: String {
        switch self {
        case .bikePaths: return String(localized: "Bike lanes, bike paths and trails where Apple Maps has them, quiet roads elsewhere.")
        case .roads: return String(localized: "Streets, avoiding highways. Usually the most direct.")
        case .footpaths: return String(localized: "Park paths, trails and pedestrian ways. Can include steps, and some paths don't allow scooters.")
        }
    }
}

enum RouteError: LocalizedError {
    case noRoute
    var errorDescription: String? { "No route found to that destination." }
}

/// Places where Apple said it has no cycling directions this session, so we go straight to road directions
/// nearby instead of failing every request first.
enum CyclingCoverage {
    private static let lock = NSLock()
    private static var missing: [CLLocationCoordinate2D] = []
    private static let radiusM: CLLocationDistance = 40_000

    static func knownMissing(near c: CLLocationCoordinate2D) -> Bool {
        let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
        return lock.withLock {
            missing.contains { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: here) < radiusM }
        }
    }

    static func markMissing(near c: CLLocationCoordinate2D) {
        guard !knownMissing(near: c) else { return }
        lock.withLock { missing.append(c) }
    }
}

/// Keeps directions requests inside Apple's limit. No limit is assumed up front: when Apple throttles, its error
/// says the limit ("maxRequests" per "windowSize" seconds, 50 per 60 s for this app as of iOS 26) and when it
/// resets. From then on requests are paced to stay just under it, and after a throttle nothing is sent until
/// the reset, so concurrent range checks don't keep hitting the limit and waiting again.
actor DirectionsPacer {
    static let shared = DirectionsPacer()

    private var sent: [Date] = []
    private var limit: (max: Int, window: TimeInterval)?
    private var pausedUntil: Date?

    /// Wait (if needed) for a turn, then count the request.
    func slot() async throws {
        while true {
            let now = Date()
            if let p = pausedUntil, p > now {
                try await Task.sleep(nanoseconds: UInt64(p.timeIntervalSince(now) * 1e9) + 200_000_000)
                continue
            }
            if let limit {
                sent.removeAll { now.timeIntervalSince($0) >= limit.window }
                // Keep a couple spare for a place the rider taps while the range check runs.
                if sent.count >= max(1, limit.max - 3), let oldest = sent.first {
                    let wait = oldest.addingTimeInterval(limit.window).timeIntervalSince(now)
                    try await Task.sleep(nanoseconds: UInt64(max(0.1, wait) * 1e9))
                    continue
                }
            }
            sent.append(now)
            if sent.count > 500 { sent.removeFirst(sent.count - 500) }
            return
        }
    }

    func learn(from e: NSError) {
        guard Self.isThrottle(e) else { return }
        if let m = Self.number("maxRequests", in: e), let w = Self.number("windowSize", in: e), m > 0, w > 0 {
            limit = (Int(m), w)
        }
        let reset = min(120, max(1, Self.number("timeUntilReset", in: e) ?? 10))
        let until = Date().addingTimeInterval(reset)
        if pausedUntil.map({ $0 < until }) ?? true { pausedUntil = until }
        #if DEBUG
        print("[pacer] Apple limit \(limit.map { "\($0.max)/\(Int($0.window)) s" } ?? "unknown"), paused \(Int(reset)) s")
        #endif
    }

    nonisolated static func isThrottle(_ e: NSError) -> Bool {
        if e.domain == MKError.errorDomain, e.code == Int(MKError.Code.loadingThrottled.rawValue) { return true }
        if e.domain == "GEOErrorDomain", e.code == -3 { return true }
        if let inner = e.userInfo[NSUnderlyingErrorKey] as? NSError { return isThrottle(inner) }
        return false
    }

    /// Find a number by key anywhere in the error's user info (GeoServices nests it in "details", sometimes
    /// one error down).
    nonisolated static func number(_ key: String, in e: NSError) -> Double? {
        func find(_ v: Any) -> Double? {
            if let d = v as? [String: Any] {
                for (k, x) in d {
                    if k == key, let n = x as? NSNumber { return n.doubleValue }
                    if k == key, let t = x as? String, let n = Double(t) { return n }
                    if let n = find(x) { return n }
                }
            } else if let a = v as? [Any] {
                for x in a { if let n = find(x) { return n } }
            } else if let err = v as? NSError {
                return find(err.userInfo)
            }
            return nil
        }
        return find(e.userInfo)
    }
}

/// MapKit directions + terrain tiles → PlannedRoute candidates.
enum RouteService {
    /// Scooters belong on bike infrastructure. MapKit only offers cycling directions to apps from iOS 26;
    /// before that we ask for road directions that avoid highways (walking routes would include stairs).
    static func directions(from origin: CLLocationCoordinate2D, to destination: MKMapItem,
                           alternates: Bool = true,
                           preference: RoutePreference = .bikePaths) async throws -> (routes: [MKRoute], bike: Bool) {
        switch preference {
        case .roads:
            return (try await calculate(origin, destination, alternates: alternates, cycling: false), false)
        case .footpaths:
            return (try await calculate(origin, destination, alternates: alternates, cycling: false, walking: true), false)
        case .bikePaths:
            break
        }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !CyclingCoverage.knownMissing(near: origin) {
            do {
                return (try await calculate(origin, destination, alternates: alternates, cycling: true), true)
            } catch {
                // Apple doesn't have cycling directions everywhere (the Florida Keys, for one). There it says
                // "Cycling Directions Not Available"; fall back to roads avoiding highways, and remember the
                // area so the rest of the range check doesn't ask for cycling again.
                guard cyclingUnavailable(error as NSError) else { throw error }
                CyclingCoverage.markMissing(near: origin)
            }
        }
        #endif
        return (try await calculate(origin, destination, alternates: alternates, cycling: false), false)
    }

    private static func calculate(_ origin: CLLocationCoordinate2D, _ destination: MKMapItem,
                                  alternates: Bool, cycling: Bool, walking: Bool = false) async throws -> [MKRoute] {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = destination
        request.requestsAlternateRoutes = alternates
        request.transportType = walking ? .walking : .automobile
        if !walking { request.highwayPreference = .avoid }
        #if compiler(>=6.2)
        if cycling, #available(iOS 26.0, *) { request.transportType = .cycling }
        #endif
        try await DirectionsPacer.shared.slot()
        let response: MKDirections.Response
        do {
            response = try await MKDirections(request: request).calculate()
        } catch {
            await DirectionsPacer.shared.learn(from: error as NSError)
            throw error
        }
        guard !response.routes.isEmpty else { throw RouteError.noRoute }
        return response.routes
    }

    /// "Cycling Directions Not Available": Apple has no cycling data here (not "no route", not a network problem).
    static func cyclingUnavailable(_ e: NSError) -> Bool {
        var err: NSError? = e
        while let x = err {
            let text = [x.localizedDescription, x.localizedFailureReason ?? "", x.localizedRecoverySuggestion ?? ""]
                .joined(separator: " ").lowercased()
            if text.contains("cycling") || text.contains("bicycl") { return true }
            err = x.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    /// Turn an MKRoute into a PlannedRoute, fetching terrain along it (falls back to flat if offline).
    static func prepare(_ route: MKRoute, destination: MKMapItem, bike: Bool,
                        preference: RoutePreference = .bikePaths) async -> PlannedRoute {
        let poly = route.polyline
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: poly.pointCount)
        poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
        let path = RoutePath(points: coords.map { GeoPoint(lat: $0.latitude, lon: $0.longitude) })
        let steps = NavStep.fromRouteSteps(route.steps.map { s -> (instruction: String, distanceM: Double, start: GeoPoint?, end: GeoPoint?) in
            let n = s.polyline.pointCount
            let pts = s.polyline.points()
            let start = n > 0 ? GeoPoint(lat: pts[0].coordinate.latitude, lon: pts[0].coordinate.longitude) : nil
            let end = n > 0 ? GeoPoint(lat: pts[n - 1].coordinate.latitude, lon: pts[n - 1].coordinate.longitude) : nil
            return (instruction: s.instructions, distanceM: s.distance, start: start, end: end)
        }, path: path)
        #if DEBUG
        print("[nav] route \(Int(path.lengthM)) m, \(route.steps.count) Apple steps → maneuvers:")
        for st in steps { print("[nav]   @\(Int(st.atM)) m  \(st.kind.rawValue)  \(st.instruction)") }
        #endif
        let distances = path.sampleDistances()
        let samplePoints = distances.compactMap { path.point(atDistance: $0) }
        let elevations = await ElevationService.elevations(samplePoints)
        let segments = RouteProfile.segments(path: path, sampleDistances: distances, elevationsM: elevations)
        return PlannedRoute(destination: destination, polyline: poly, path: path, steps: steps, segments: segments,
                            hasElevation: elevations != nil, climbM: RouteProfile.totalClimbM(segments), isBikeRoute: bike,
                            preference: preference)
    }

    /// Legs (start → stop 1, stop 1 → stop 2, …, last stop → destination), each already prepared, joined into
    /// one route. Each stop becomes a "Stop at …" maneuver; only the destination ends the ride.
    static func join(_ legs: [PlannedRoute], stops: [MKMapItem]) -> PlannedRoute? {
        guard let last = legs.last else { return nil }
        if legs.count == 1 { return last }
        let joined = RouteLegs.join(legs.map { RouteLeg(points: $0.path.points, steps: $0.steps, segments: $0.segments) },
                                    stopNames: stops.map { $0.name ?? "" })
        let coords = joined.path.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        var r = PlannedRoute(destination: last.destination,
                             polyline: MKPolyline(coordinates: coords, count: coords.count),
                             path: joined.path, steps: joined.steps, segments: joined.segments,
                             hasElevation: legs.allSatisfy(\.hasElevation),
                             climbM: RouteProfile.totalClimbM(joined.segments),
                             isBikeRoute: legs.allSatisfy(\.isBikeRoute),
                             preference: last.preference)
        r.stops = stops
        r.stopAtM = joined.stopAtM
        r.choseForHills = legs.contains(where: \.choseForHills)
        return r
    }
}

/// Real-road rays for the Navigate range map: an Apple Maps route (bike routing on iOS 26, so bike paths and
/// trails count; road routing avoiding highways before that) toward a point far out in one direction, with
/// terrain along it, as a `ReachProfile`.
enum RoadReachService {
    struct Result {
        var profile: ReachProfile
        var bike: Bool
        var hasTerrain: Bool
    }

    enum Outcome {
        /// A route (or, if no route goes that way at all, a closed direction).
        case done(Result)
        /// Couldn't find out; the reason is shown on the map card so problems are visible, not silent.
        case failed(String)
    }

    /// One direction: an Apple Maps route toward a point `aimM` out, with terrain along it.
    static func profile(origin: GeoPoint, bearingDeg: Double, aimM: Double) async -> Outcome {
        let from = CLLocationCoordinate2D(latitude: origin.lat, longitude: origin.lon)
        var bike = false
        // Aim out first; if there's no route that way (open water, no roads), aim closer, down to a tenth, so
        // a shore a few km away (Chicago's lakefront from the West Side) still gets its land, not a closed
        // direction. Each closer try only happens after a farther one failed.
        for fraction in [1.0, 0.5, 0.25, 0.1] {
            let aimD = aimM * fraction
            let aim = Geo.destination(origin, bearingDeg: bearingDeg, distanceM: aimD)
            let dest = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: aim.lat, longitude: aim.lon)))
            let route: MKRoute
            do {
                let r = try await directions(from: from, to: dest)
                guard let first = r.routes.first else { continue }
                route = first; bike = r.bike
            } catch RouteError.noRoute {
                continue
            } catch {
                let ns = error as NSError
                #if DEBUG
                print("[reach] \(Int(bearingDeg))°: \(ns.domain) \(ns.code) \(ns.localizedDescription)")
                #endif
                // Only a network problem or Apple's rate limit means "couldn't find out". Any other answer
                // ("No Route Available" comes back from GeoServices, not always as MKError.directionsNotFound)
                // means nothing routable at that aim point, e.g. out on the lake: try closer, else closed.
                if isTransient(ns) { return .failed(ns.localizedDescription) }
                continue
            }
            let path = RoutePath(points: points(route.polyline))
            guard let end = path.points.last, path.lengthM > 50 else { continue }
            let gap = Geo.distanceM(end, aim)
            // Apple snapped the aim point to a road right beside us: nothing that way at this distance.
            if Geo.distanceM(origin, end) < 300, gap > aimD * 0.5 { continue }
            // Wherever the route actually goes (along a shore, round a lake) is where the reach is drawn.
            let d = path.sampleDistances(spacingM: 150, maxSamples: 120)
            let elevations = await ElevationService.elevations(d.compactMap { path.point(atDistance: $0) })
            let segs = RouteProfile.segments(path: path, sampleDistances: d, elevationsM: elevations)
            var profile = ReachProfile.road(origin: origin, bearingDeg: bearingDeg, path: path, segments: segs)
            // Apple snaps an unreachable aim point to the nearest road; stopping well short means the road
            // ends there (a shoreline), so nothing past it counts.
            // A farther aim this way couldn't be routed (water), so nothing past this route's end counts either.
            profile.deadEnd = gap > aimD * 0.35 || fraction < 1
            #if DEBUG
            print("[reach] \(Int(bearingDeg))°: \(bike ? "bike" : "road") route \(Int(path.lengthM)) m, ends \(Int(profile.crowM.last ?? 0)) m out\(profile.deadEnd ? " (dead end)" : "")")
            #endif
            return .done(Result(profile: profile, bike: bike, hasTerrain: elevations != nil))
        }
        #if DEBUG
        print("[reach] \(Int(bearingDeg))°: no route that way, closed")
        #endif
        return .done(Result(profile: .blocked(bearingDeg: bearingDeg), bike: bike, hasTerrain: true))
    }

    /// One direction request. If Apple says slow down, the pacer waits out Apple's reset time (from its own
    /// error) before any request goes again; then this one is retried.
    private static func directions(from: CLLocationCoordinate2D, to: MKMapItem) async throws -> (routes: [MKRoute], bike: Bool) {
        var attempt = 0
        while true {
            do {
                return try await RouteService.directions(from: from, to: to, alternates: false)
            } catch {
                let ns = error as NSError
                guard DirectionsPacer.isThrottle(ns), attempt < 4 else { throw error }
                attempt += 1
                #if DEBUG
                print("[reach] Apple throttled directions; retrying when its limit resets")
                #endif
            }
        }
    }

    /// Offline, timed out, server trouble or throttled: worth asking again later. Everything else is an answer.
    private static func isTransient(_ e: NSError) -> Bool {
        if e.localizedDescription.lowercased().contains("no route") { return false }
        if RouteService.cyclingUnavailable(e) { return false }
        // "Directions Not Available" (MKError.serverFailure, code 2) is Apple's answer for an aim point it can't
        // reach at all, e.g. out in the Gulf. Not a server problem: try closer, else the direction is closed.
        if e.localizedDescription.lowercased().contains("not available") { return false }
        if e.domain == NSURLErrorDomain { return true }
        if e.domain == MKError.errorDomain {
            return e.code == Int(MKError.Code.serverFailure.rawValue) || e.code == Int(MKError.Code.loadingThrottled.rawValue)
        }
        if let inner = e.userInfo[NSUnderlyingErrorKey] as? NSError { return isTransient(inner) }
        let text = e.localizedDescription.lowercased()
        return text.contains("network") || text.contains("offline") || text.contains("timed out") || text.contains("throttl")
    }

    private static func points(_ poly: MKPolyline) -> [GeoPoint] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: poly.pointCount)
        poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
        return coords.map { GeoPoint(lat: $0.latitude, lon: $0.longitude) }
    }
}

/// Terrain heights from the AWS Terrain Tiles set (see NaveeCore/TerrainTiles.swift): a few dozen PNG tiles
/// cover a whole range map, decoded once and kept for the session. No per-point quota, unlike Open-Meteo's
/// elevation API, which counted every point as a call and ran out after one or two range maps.
enum ElevationService {
    private actor Store {
        var tiles: [TerrainTiles.Tile: [Float]] = [:]
        var order: [TerrainTiles.Tile] = []
        var inflight: [TerrainTiles.Tile: Task<[Float]?, Never>] = [:]

        func heights(_ t: TerrainTiles.Tile) async -> [Float]? {
            if let h = tiles[t] { return h }
            if let task = inflight[t] { return await task.value }
            let task = Task { await ElevationService.download(t) }
            inflight[t] = task
            let h = await task.value
            inflight[t] = nil
            if let h {
                tiles[t] = h; order.append(t)
                if order.count > 160 { tiles[order.removeFirst()] = nil }   // ~40 MB at most
            }
            return h
        }
    }
    private static let store = Store()

    /// Heights at `points`. Zoom 11 (~57 m pixels) for routes; the range map's coarse grid uses 10.
    static func elevations(_ points: [GeoPoint], zoom: Int = TerrainTiles.zoom) async -> [Double]? {
        guard !points.isEmpty else { return nil }
        let located = points.map { TerrainTiles.locate($0, zoom: zoom) }
        let needed = Array(Set(located.map(\.tile)))
        var got: [TerrainTiles.Tile: [Float]] = [:]
        await withTaskGroup(of: (TerrainTiles.Tile, [Float]?).self) { group in
            for t in needed { group.addTask { (t, await store.heights(t)) } }
            for await (t, h) in group { if let h { got[t] = h } }
        }
        guard got.count == needed.count else {
            #if DEBUG
            print("[elevation] \(needed.count - got.count) of \(needed.count) terrain tiles failed")
            #endif
            return nil
        }
        return located.map { TerrainTiles.sample(got[$0.tile]!, px: $0.px, py: $0.py) }
    }

    /// Download one tile and decode its pixels straight from the PNG's own bytes (no colour conversion,
    /// which would change the heights packed into the colours).
    fileprivate static func download(_ t: TerrainTiles.Tile) async -> [Float]? {
        guard let url = URL(string: t.url) else { return nil }
        for attempt in 0..<2 {
            var req = URLRequest(url: url)
            req.timeoutInterval = 10
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200,
               let img = UIImage(data: data)?.cgImage,
               img.width == 256, img.height == 256, img.bitsPerComponent == 8,
               let raw = img.dataProvider?.data as Data? {
                let bpp = img.bitsPerPixel / 8, row = img.bytesPerRow
                guard bpp == 3 || bpp == 4 else { return nil }
                // Where R, G and B sit in each pixel's bytes (ImageIO may hand back RGB, RGBX, XRGB or BGRX).
                var ri = 0, gi = 1, bi = 2
                if bpp == 4 {
                    let a = img.alphaInfo
                    let alphaFirst = a == .first || a == .premultipliedFirst || a == .noneSkipFirst
                    if img.bitmapInfo.contains(.byteOrder32Little) {
                        if alphaFirst { ri = 2; gi = 1; bi = 0 } else { ri = 3; gi = 2; bi = 1 }
                    } else if alphaFirst {
                        ri = 1; gi = 2; bi = 3
                    }
                }
                var out = [Float](repeating: 0, count: 256 * 256)
                raw.withUnsafeBytes { (b: UnsafeRawBufferPointer) in
                    for y in 0..<256 {
                        for x in 0..<256 {
                            let o = y * row + x * bpp
                            out[y * 256 + x] = Float(TerrainTiles.height(r: b[o + ri], g: b[o + gi], b: b[o + bi]))
                        }
                    }
                }
                return out
            }
            if attempt == 0 { try? await Task.sleep(nanoseconds: 700_000_000) }
        }
        return nil
    }
}

/// Current temperature and wind from Open-Meteo. Wind is scaled from the 10 m forecast height down to rider
/// height (~1.2 m) with a log wind profile for suburban roughness — roughly ×0.55.
enum WeatherService {
    static let riderHeightWindScale = 0.55

    private struct Response: Decodable {
        struct Current: Decodable {
            let temperature_2m: Double
            let wind_speed_10m: Double
            let wind_direction_10m: Double
        }
        let current: Current
    }

    static func current(at p: GeoPoint) async -> RideWeather? {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", p.lat)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", p.lon)),
            URLQueryItem(name: "current", value: "temperature_2m,wind_speed_10m,wind_direction_10m"),
            URLQueryItem(name: "wind_speed_unit", value: "ms"),
        ]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 6
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let r = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return RideWeather(airTempC: r.current.temperature_2m,
                           windSpeedMs: r.current.wind_speed_10m * riderHeightWindScale,
                           windFromDeg: r.current.wind_direction_10m)
    }
}

/// Destination autocomplete (MKLocalSearchCompleter) for the search field.
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            if query.trimmingCharacters(in: .whitespaces).isEmpty { results = [] } else { completer.queryFragment = query }
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func setRegion(around c: CLLocationCoordinate2D) {
        completer.region = MKCoordinateRegion(center: c, latitudinalMeters: 40_000, longitudinalMeters: 40_000)
    }

    func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        results = Array(completer.results.prefix(8))
    }

    func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) { results = [] }

    func mapItem(for completion: MKLocalSearchCompletion) async -> MKMapItem? {
        let response = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start()
        return response?.mapItems.first
    }
}
