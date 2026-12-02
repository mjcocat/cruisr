import SwiftUI
import MapKit
import NaveeCore

/// MKMapView wrapper (works on iOS 16). Draws the route split where the charge runs out: the reachable part
/// in blue, the part you can't reach in dashed red, with a marker at the out-of-charge point — the same idea
/// as an EV nav showing "you'll arrive with 0% here".
struct RouteMapView: UIViewRepresentable {
    var path: RoutePath
    /// Absolute distance along the route at which the pack would be empty (nil = reaches the destination).
    var emptyAtM: Double?
    var destination: CLLocationCoordinate2D
    /// When navigating: follow the rider. Real rides use the device location puck; demo passes a coordinate.
    var follow: Bool = false
    var simulatedRider: CLLocationCoordinate2D? = nil
    var headingDeg: Double? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.overrideUserInterfaceStyle = .dark
        map.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        // Only rebuild overlays when the split moves meaningfully (≥ 50 m) or the route changes.
        let key = "\(path.points.count)-\(path.lengthM.rounded())-\(emptyAtM.map { Int($0 / 50) } ?? -1)"
        if key != c.overlayKey {
            c.overlayKey = key
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { !($0 is MKUserLocation) })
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
            if !follow, let first = map.overlays.first {
                let rect = map.overlays.dropFirst().reduce(first.boundingMapRect) { $0.union($1.boundingMapRect) }
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 60, left: 40, bottom: 60, right: 40), animated: false)
            }
        }

        if follow {
            if let rider = simulatedRider {
                map.showsUserLocation = false
                if c.rider == nil { let a = MKPointAnnotation(); a.title = "You"; c.rider = a; map.addAnnotation(a) }
                if !map.annotations.contains(where: { $0 === c.rider }) { map.addAnnotation(c.rider!) }
                c.rider?.coordinate = rider
                let cam = MKMapCamera(lookingAtCenter: rider, fromDistance: 600, pitch: 45, heading: headingDeg ?? 0)
                map.setCamera(cam, animated: true)
            } else if map.userTrackingMode != .followWithHeading {
                map.showsUserLocation = true
                map.setUserTrackingMode(.followWithHeading, animated: true)
            }
        }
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
        var rider: MKPointAnnotation?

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
            case "You": v.glyphImage = UIImage(systemName: "scooter"); v.markerTintColor = UIColor(Theme.accent)
            default: v.glyphImage = UIImage(systemName: "flag.checkered"); v.markerTintColor = UIColor(Theme.ok)
            }
            return v
        }
    }
}
