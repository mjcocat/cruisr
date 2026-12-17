import SwiftUI
import MapKit
import NaveeCore

/// How the navigation map is framed. Stored in UserDefaults ("nav.mapMode") so the choice sticks.
enum NavMapMode: String, CaseIterable, Identifiable {
    /// Tilted 3D view behind the rider, rotating with the direction of travel (car-nav style).
    case perspective
    /// Flat top-down view, rotated so the direction of travel is always up.
    case headingUp
    /// Flat top-down view with north always up — like a paper map.
    case northUp
    /// The whole remaining route on screen (or free pan with no route), north up.
    case overview

    var id: String { rawValue }

    var label: String {
        switch self {
        case .perspective: return "3D"
        case .headingUp: return "2D heading up"
        case .northUp: return "2D north up"
        case .overview: return "Overview"
        }
    }

    var symbol: String {
        switch self {
        case .perspective: return "view.3d"
        case .headingUp: return "location.north.line"
        case .northUp: return "safari"
        case .overview: return "map"
        }
    }
}

/// Shared map-view button: pick the framing mode and toggle satellite imagery. Both the Ride page and
/// turn-by-turn navigation use this. The owner passes bindings (its own @AppStorage) so toggling reliably
/// re-renders the map, and `modes` lets a screen offer a subset (the Ride page omits Overview).
struct MapModeButton: View {
    @Binding var mapModeRaw: String
    @Binding var satellite: Bool
    var modes: [NavMapMode] = NavMapMode.allCases

    private var mapMode: NavMapMode { NavMapMode(rawValue: mapModeRaw) ?? .perspective }

    var body: some View {
        Menu {
            Picker("Map view", selection: $mapModeRaw) {
                ForEach(modes) { m in
                    Label(m.label, systemImage: m.symbol).tag(m.rawValue)
                }
            }
            Toggle(isOn: $satellite) { Label("Satellite", systemImage: "globe.americas.fill") }
        } label: {
            Image(systemName: mapMode.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Theme.outline.opacity(0.6)))
        }
        .accessibilityLabel("Map view: \(mapMode.label)")
    }
}

/// MKMapView wrapper (works on iOS 16+). With a route it draws the reachable part in blue and the part the
/// charge can't reach in dashed red, with a marker at the out-of-charge point. With `path == nil` (the Ride
/// page) it's just a live follow map — same framing modes, same styling, no route overlays.
struct RouteMapView: UIViewRepresentable {
    var path: RoutePath? = nil
    /// Absolute distance along the route at which the pack would be empty (nil = reaches the destination).
    var emptyAtM: Double? = nil
    var destination: CLLocationCoordinate2D? = nil
    /// Stops on a multi-stop route, in riding order (numbered markers).
    var stops: [CLLocationCoordinate2D] = []
    var mode: NavMapMode? = nil
    /// Rider position: map-matched during navigation, raw GPS on the Ride page.
    var rider: CLLocationCoordinate2D? = nil
    /// Draw our own scooter marker at `rider` (demo navigation — there's no real GPS dot to show).
    var showRiderMarker = false
    /// Direction of travel, degrees true.
    var headingDeg: Double? = nil
    /// How far along the route the rider is, for the overview framing.
    var progressM: Double = 0
    var satellite = false
    /// Bump this to recenter the map on the rider (used by the Ride page's recenter button).
    var recenterTick: Int = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.overrideUserInterfaceStyle = .dark
        // A sensible default so the map never flashes the whole globe before the first fix/route.
        map.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 41.97, longitude: -88.04),
                                        span: MKCoordinateSpan(latitudeDelta: 0.05, longitudeDelta: 0.05))
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator

        if c.satellite != satellite {
            c.satellite = satellite
            if satellite {
                map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .realistic)
            } else {
                let cfg = MKStandardMapConfiguration(elevationStyle: .realistic, emphasisStyle: .muted)
                cfg.pointOfInterestFilter = .excludingAll
                map.preferredConfiguration = cfg
            }
        }

        if let path, let destination {
            // Only rebuild overlays when the split moves meaningfully (≥ 50 m) or the route changes.
            let key = "\(path.points.count)-\(path.lengthM.rounded())-\(emptyAtM.map { Int($0 / 50) } ?? -1)-\(stops.count)"
            if key != c.overlayKey {
                c.overlayKey = key
                map.removeOverlays(map.overlays)
                map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) && $0 !== c.riderMarker })
                let split = emptyAtM.map { min($0, path.lengthM) } ?? path.lengthM
                let reach = coords(from: 0, to: split)
                if reach.count >= 2 { map.addOverlay(Tagged(coordinates: reach, count: reach.count, tag: .reachable)) }
                if split < path.lengthM {
                    let rest = coords(from: split, to: path.lengthM)
                    if rest.count >= 2 { map.addOverlay(Tagged(coordinates: rest, count: rest.count, tag: .unreachable)) }
                    if let p = path.point(atDistance: split) {
                        let a = MKPointAnnotation(); a.title = "Out of charge"
                        a.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
                        map.addAnnotation(a)
                    }
                }
                let dest = MKPointAnnotation(); dest.coordinate = destination; dest.title = "Destination"
                map.addAnnotation(dest)
                for (i, s) in stops.enumerated() {
                    let a = StopAnnotation(number: i + 1); a.coordinate = s
                    map.addAnnotation(a)
                }
                if mode == nil { fit(map, from: 0, animated: false) }
            }
        } else if c.overlayKey != "none" {
            // No route (Ride page): clear any route overlays/markers left from a previous use.
            c.overlayKey = "none"
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) && $0 !== c.riderMarker })
        }

        // Demo rider marker (a real ride shows the system's blue location dot instead).
        if showRiderMarker, let rider {
            if c.riderMarker == nil { let a = MKPointAnnotation(); a.title = "You"; c.riderMarker = a }
            c.riderMarker!.coordinate = rider
            if !map.annotations.contains(where: { $0 === c.riderMarker }) { map.addAnnotation(c.riderMarker!) }
            map.showsUserLocation = false
        } else if let m = c.riderMarker {
            map.removeAnnotation(m); c.riderMarker = nil
            map.showsUserLocation = true
        }

        // Manual recenter request (Ride page button).
        if c.lastRecenter != recenterTick {
            c.lastRecenter = recenterTick
            if let rider { map.setCenter(rider, animated: true) }
        }

        guard let mode else { return }
        let modeChanged = c.lastMode != mode
        c.lastMode = mode
        map.isRotateEnabled = mode == .overview
        map.isPitchEnabled = mode == .overview

        switch mode {
        case .overview:
            if path != nil {
                // Frame the route once on entering the mode, then leave it to the rider's fingers.
                if modeChanged { fit(map, from: progressM, animated: true) }
            } else if modeChanged, let rider {
                // No route: just center on the rider, then free pan/zoom.
                map.setCenter(rider, animated: true)
            }
        case .perspective, .headingUp, .northUp:
            guard let rider else { return }
            let heading = mode == .northUp ? 0 : (headingDeg ?? map.camera.heading)
            let cam = MKMapCamera(lookingAtCenter: rider,
                                  fromDistance: mode == .perspective ? 600 : 900,
                                  pitch: mode == .perspective ? 50 : 0,
                                  heading: heading)
            map.setCamera(cam, animated: true)
        }
    }

    /// Zoom to the route from `from` metres onward (whole route when 0), north up and flat.
    private func fit(_ map: MKMapView, from: Double, animated: Bool) {
        guard let path, let destination else { return }
        let pts = coords(from: from, to: path.lengthM) + [destination]
        guard pts.count >= 2 else { return }
        let line = MKPolyline(coordinates: pts, count: pts.count)
        map.setCamera(MKMapCamera(lookingAtCenter: map.centerCoordinate, fromDistance: map.camera.centerCoordinateDistance,
                                  pitch: 0, heading: 0), animated: false)
        map.setVisibleMapRect(line.boundingMapRect, edgePadding: UIEdgeInsets(top: 160, left: 50, bottom: 260, right: 50),
                              animated: animated)
    }

    private func coords(from a: Double, to b: Double) -> [CLLocationCoordinate2D] {
        guard let path else { return [] }
        var out: [CLLocationCoordinate2D] = []
        if let p = path.point(atDistance: a) { out.append(.init(latitude: p.lat, longitude: p.lon)) }
        for (i, d) in path.cumulativeM.enumerated() where d > a && d < b {
            out.append(.init(latitude: path.points[i].lat, longitude: path.points[i].lon))
        }
        if let p = path.point(atDistance: b) { out.append(.init(latitude: p.lat, longitude: p.lon)) }
        return out
    }

    final class Tagged: MKPolyline {
        enum Tag { case reachable, unreachable }
        var tag: Tag = .reachable
        convenience init(coordinates: [CLLocationCoordinate2D], count: Int, tag: Tag) {
            self.init(coordinates: coordinates, count: count)
            self.tag = tag
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var overlayKey = ""
        var riderMarker: MKPointAnnotation?
        var lastMode: NavMapMode?
        var satellite: Bool?
        var lastRecenter = 0

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? Tagged else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKPolylineRenderer(polyline: line)
            r.lineWidth = 6
            r.lineCap = .round
            switch line.tag {
            case .reachable: r.strokeColor = UIColor(Theme.blue)
            case .unreachable: r.strokeColor = UIColor(Theme.danger); r.lineDashPattern = [2, 10]
            }
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            let v = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "m")
            if let s = annotation as? StopAnnotation {
                v.glyphText = "\(s.number)"; v.markerTintColor = UIColor(Theme.blue); v.displayPriority = .required
                return v
            }
            switch (annotation.title ?? nil) ?? "" {
            case "Out of charge": v.glyphImage = UIImage(systemName: "bolt.slash.fill"); v.markerTintColor = UIColor(Theme.danger)
            case "You":
                v.glyphImage = UIImage(systemName: "scooter"); v.markerTintColor = UIColor(Theme.accent)
                v.displayPriority = .required
            default: v.glyphImage = UIImage(systemName: "flag.checkered"); v.markerTintColor = UIColor(Theme.ok)
            }
            return v
        }
    }
}

/// A numbered stop on a multi-stop route (route preview and navigation maps).
final class StopAnnotation: MKPointAnnotation {
    let number: Int
    init(number: Int) { self.number = number; super.init(); title = String(localized: "Stop \(number)") }
}
