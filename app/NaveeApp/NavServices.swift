import Foundation
import MapKit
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
    /// True when we picked a different route than Apple's first choice because it saves energy.
    var choseForEnergy = false

    var name: String { destination.name ?? "Destination" }
    var destinationPoint: GeoPoint {
        let c = destination.placemark.coordinate
        return GeoPoint(lat: c.latitude, lon: c.longitude)
    }
}

enum RouteError: LocalizedError {
    case noRoute
    var errorDescription: String? { "No route found to that destination." }
}

/// MapKit directions + Open-Meteo terrain → PlannedRoute candidates.
enum RouteService {
    /// Scooters belong on bike infrastructure. MapKit only offers cycling directions to apps from iOS 26;
    /// before that we ask for road directions that avoid highways (walking routes would include stairs).
    static func directions(from origin: CLLocationCoordinate2D, to destination: MKMapItem,
                           alternates: Bool = true) async throws -> (routes: [MKRoute], bike: Bool) {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = destination
        request.requestsAlternateRoutes = alternates
        var bike = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            request.transportType = .cycling
            bike = true
        } else {
            request.transportType = .automobile
            request.highwayPreference = .avoid
        }
        #else
        request.transportType = .automobile
        request.highwayPreference = .avoid
        #endif
        let response = try await MKDirections(request: request).calculate()
        guard !response.routes.isEmpty else { throw RouteError.noRoute }
        return (response.routes, bike)
    }

    /// Turn an MKRoute into a PlannedRoute, fetching terrain along it (falls back to flat if offline).
    static func prepare(_ route: MKRoute, destination: MKMapItem, bike: Bool) async -> PlannedRoute {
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
                            hasElevation: elevations != nil, climbM: RouteProfile.totalClimbM(segments), isBikeRoute: bike)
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

    /// nil = couldn't find out (offline, throttled): keep the straight-line estimate for this direction.
    static func profile(origin: GeoPoint, bearingDeg: Double, radiusM: Double) async -> Result? {
        let from = CLLocationCoordinate2D(latitude: origin.lat, longitude: origin.lon)
        var bike = false
        // Aim far out first; if there's no route that way (open water, no roads), aim closer.
        for fraction in [1.0, 0.5] {
            let aimD = radiusM * fraction
            let aim = Geo.destination(origin, bearingDeg: bearingDeg, distanceM: aimD)
            let dest = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: aim.lat, longitude: aim.lon)))
            let route: MKRoute
            do {
                let r = try await directions(from: from, to: dest)
                guard let first = r.routes.first else { continue }
                route = first; bike = r.bike
            } catch let e as MKError where e.code != .serverFailure && e.code != .loadingThrottled {
                // No route (an aim point out in the lake can come back as "not found" or "no placemark"):
                // try closer, and if nothing works this direction is closed.
                continue
            } catch RouteError.noRoute {
                continue
            } catch {
                #if DEBUG
                print("[reach] \(Int(bearingDeg))°: routing failed (\(error.localizedDescription)), keeping estimate")
                #endif
                return nil
            }
            let path = RoutePath(points: points(route.polyline))
            guard let end = path.points.last, path.lengthM > 50 else { continue }
            let gap = Geo.distanceM(end, aim)
            // Apple snapped the aim point to a road right beside us: nothing that way at this distance.
            if Geo.distanceM(origin, end) < 300, gap > aimD * 0.5 { continue }
            // Wherever the route actually goes (along a shore, round a lake) is where the reach is drawn, so a
            // route that bends away from the aim is still good information.
            let d = path.sampleDistances(spacingM: max(200, path.lengthM / 40), maxSamples: 41)
            let elevations = await ElevationService.elevations(d.compactMap { path.point(atDistance: $0) })
            let segs = RouteProfile.segments(path: path, sampleDistances: d, elevationsM: elevations)
            var profile = ReachProfile.road(origin: origin, bearingDeg: bearingDeg, path: path, segments: segs)
            // Apple snaps an unreachable aim point to the nearest road; stopping well short means the road
            // ends there (a shoreline), so nothing past it counts.
            profile.deadEnd = gap > aimD * 0.35
            #if DEBUG
            print("[reach] \(Int(bearingDeg))°: \(bike ? "bike" : "road") route \(Int(path.lengthM)) m, ends \(Int(profile.crowM.last ?? 0)) m out\(profile.deadEnd ? " (dead end)" : "")")
            #endif
            return Result(profile: profile, bike: bike, hasTerrain: elevations != nil)
        }
        #if DEBUG
        print("[reach] \(Int(bearingDeg))°: no route that way, closed")
        #endif
        return Result(profile: .blocked(bearingDeg: bearingDeg), bike: bike, hasTerrain: true)
    }

    /// One direction request, retried once after a pause if Apple asks us to slow down.
    private static func directions(from: CLLocationCoordinate2D, to: MKMapItem) async throws -> (routes: [MKRoute], bike: Bool) {
        // Apple allows roughly 50 direction requests a minute; back off and retry when it says slow down.
        var wait: UInt64 = 5
        for _ in 0..<3 {
            do {
                return try await RouteService.directions(from: from, to: to, alternates: false)
            } catch let e as MKError where e.code == .loadingThrottled {
                #if DEBUG
                print("[reach] throttled by Apple, waiting \(wait) s")
                #endif
                try await Task.sleep(nanoseconds: wait * 1_000_000_000)
                wait *= 2
            }
        }
        return try await RouteService.directions(from: from, to: to, alternates: false)
    }

    private static func points(_ poly: MKPolyline) -> [GeoPoint] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: poly.pointCount)
        poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
        return coords.map { GeoPoint(lat: $0.latitude, lon: $0.longitude) }
    }
}

/// Terrain heights from Open-Meteo's free elevation API (Copernicus 90 m DEM, ≤100 points per call).
enum ElevationService {
    /// Heights already fetched this session, by ~10 m grid cell, so re-planning, moving the start point or
    /// switching scooters doesn't ask Open-Meteo again (and doesn't run into its rate limit).
    private actor Cache {
        var heights: [String: Double] = [:]
        func get(_ keys: [String]) -> [String: Double] {
            var out: [String: Double] = [:]
            for k in keys { if let h = heights[k] { out[k] = h } }
            return out
        }
        func put(_ pairs: [(String, Double)]) {
            if heights.count > 50_000 { heights.removeAll() }
            for (k, h) in pairs { heights[k] = h }
        }
    }
    private static let cache = Cache()
    private static func key(_ p: GeoPoint) -> String { String(format: "%.4f,%.4f", p.lat, p.lon) }

    static func elevations(_ points: [GeoPoint]) async -> [Double]? {
        guard !points.isEmpty else { return nil }
        let keys = points.map(key)
        var known = await cache.get(keys)
        // Only the points not seen before, once each.
        var missing: [GeoPoint] = [], seen = Set<String>()
        for (p, k) in zip(points, keys) where known[k] == nil && !seen.contains(k) { missing.append(p); seen.insert(k) }
        if !missing.isEmpty {
            let chunks = stride(from: 0, to: missing.count, by: 100).map { Array(missing[$0..<min($0 + 100, missing.count)]) }
            for chunk in chunks {
                guard let e = await fetchRetrying(chunk) else {
                    #if DEBUG
                    print("[elevation] Open-Meteo failed for \(chunk.count) points")
                    #endif
                    return nil
                }
                let pairs = zip(chunk.map(key), e).map { ($0, $1) }
                await cache.put(pairs)
                for (k, h) in pairs { known[k] = h }
            }
        }
        let out = keys.compactMap { known[$0] }
        return out.count == points.count ? out : nil
    }

    /// One request, retried twice with a pause if the service is busy or rate-limiting (HTTP 429 / 5xx).
    private static func fetchRetrying(_ pts: [GeoPoint]) async -> [Double]? {
        for attempt in 0..<3 {
            do { return try await fetch(pts) } catch {
                if attempt < 2 { try? await Task.sleep(nanoseconds: UInt64(1.5 * Double(attempt + 1) * 1_000_000_000)) }
            }
        }
        return nil
    }

    private struct Response: Decodable { let elevation: [Double] }

    private static func fetch(_ pts: [GeoPoint]) async throws -> [Double] {
        var c = URLComponents(string: "https://api.open-meteo.com/v1/elevation")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: pts.map { String(format: "%.5f", $0.lat) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: pts.map { String(format: "%.5f", $0.lon) }.joined(separator: ",")),
        ]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 8
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        let e = try JSONDecoder().decode(Response.self, from: data).elevation
        guard e.count == pts.count else { throw URLError(.cannotParseResponse) }
        return e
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
