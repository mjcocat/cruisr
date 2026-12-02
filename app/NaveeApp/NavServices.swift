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
    static func directions(from origin: CLLocationCoordinate2D, to destination: MKMapItem) async throws -> (routes: [MKRoute], bike: Bool) {
        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: origin))
        request.destination = destination
        request.requestsAlternateRoutes = true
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

/// Terrain heights from Open-Meteo's free elevation API (Copernicus 90 m DEM, ≤100 points per call).
enum ElevationService {
    static func elevations(_ points: [GeoPoint]) async -> [Double]? {
        guard !points.isEmpty else { return nil }
        let chunks = stride(from: 0, to: points.count, by: 100).map { Array(points[$0..<min($0 + 100, points.count)]) }
        do {
            return try await withThrowingTaskGroup(of: (Int, [Double]).self) { group in
                for (i, chunk) in chunks.enumerated() {
                    group.addTask { (i, try await fetch(chunk)) }
                }
                var parts = [[Double]](repeating: [], count: chunks.count)
                for try await (i, e) in group { parts[i] = e }
                let all = parts.flatMap { $0 }
                return all.count == points.count ? all : nil
            }
        } catch {
            return nil
        }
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
