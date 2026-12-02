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
    /// The whole remaining route on screen, north up; pan and zoom freely.
    case overview

    var id: String { rawValue }

    var label: String {
        switch self {
        case .perspective: return "3D"
        case .headingUp: return "2D heading up"
        case .northUp: return "2D north up"
        case .overview: return "Route overview"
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

/// MKMapView wrapper (works on iOS 16). Draws the route split where the charge runs out: the reachable part
/// in blue, the part you can't reach in dashed red, with a marker at the out-of-charge point.
///
/// With `mode == nil` (route preview) it simply fits the route. During navigation it frames the rider
/// according to `mode`, driven by the map-matched rider position so every mode behaves the same on a real
/// ride and in demo mode.
struct RouteMapView: UIViewRepresentable {
    var path: RoutePath
    /// Absolute distance along the route at which the pack would be empty (nil = reaches the destination).
    var emptyAtM: Double?
    var destination: CLLocationCoordinate2D
    var mode: NavMapMode? = nil
    /// Map-matched rider position (navigation only).
    var rider: CLLocationCoordinate2D? = nil
    /// Draw our own scooter marker at `rider` (demo mode — there's no real GPS dot to show).
    var showRiderMarker = false
    /// Direction of travel, degrees true.
    var headingDeg: Double? = nil
    /// How far along the route the rider is, for the overview framing.
    var progressM: Double = 0
    var satellite = false

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.overrideUserInterfaceStyle = .dark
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

        // Only rebuild overlays when the split moves meaningfully (≥ 50 m) or the route changes.
        let key = "\(path.points.count)-\(path.lengthM.rounded())-\(emptyAtM.map { Int($0 / 50) } ?? -1)"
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
            if mode == nil { fit(map, from: 0, animated: false) }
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

        guard let mode else { return }
        let modeChanged = c.lastMode != mode
        c.lastMode = mode
        map.isRotateEnabled = mode == .overview
        map.isPitchEnabled = mode == .overview

        switch mode {
        case .overview:
            // Frame once on entering the mode, then leave the map to the rider's fingers.
            if modeChanged { fit(map, from: progressM, animated: true) }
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
        let pts = coords(from: from, to: path.lengthM) + [destination]
        guard pts.count >= 2 else { return }
        let line = MKPolyline(coordinates: pts, count: pts.count)
        map.setCamera(MKMapCamera(lookingAtCenter: map.centerCoordinate, fromDistance: map.camera.centerCoordinateDistance,
                                  pitch: 0, heading: 0), animated: false)
        map.setVisibleMapRect(line.boundingMapRect, edgePadding: UIEdgeInsets(top: 160, left: 50, bottom: 260, right: 50),
                              animated: animated)
    }

    private func coords(from a: Double, to b: Double) -> [CLLocationCoordinate2D] {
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
