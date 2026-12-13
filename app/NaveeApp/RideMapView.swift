import SwiftUI
import MapKit
import NaveeCore

/// The speed palette used on ride maps, charts and the list's route outlines: cool and calm when slow, warm
/// when fast. Fractions come from `RideAnalysis.colorFraction`.
enum RideColors {
    static let stops: [(Double, UInt32)] = [
        (0.00, 0x3D7BFF),   // blue
        (0.30, 0x20D3A3),   // Cruisr teal
        (0.55, 0xB6E04A),   // lime
        (0.78, 0xFFB23F),   // amber
        (1.00, 0xFF4D5E),   // red
    ]

    static func uiColor(_ f: Double) -> UIColor {
        let f = min(1, max(0, f))
        var lo = stops[0], hi = stops[stops.count - 1]
        for i in 1..<stops.count where f <= stops[i].0 { lo = stops[i - 1]; hi = stops[i]; break }
        let t = hi.0 > lo.0 ? (f - lo.0) / (hi.0 - lo.0) : 0
        func ch(_ c: UInt32, _ shift: UInt32) -> CGFloat { CGFloat((c >> shift) & 0xFF) / 255 }
        let r = ch(lo.1, 16) + (ch(hi.1, 16) - ch(lo.1, 16)) * t
        let g = ch(lo.1, 8) + (ch(hi.1, 8) - ch(lo.1, 8)) * t
        let b = ch(lo.1, 0) + (ch(hi.1, 0) - ch(lo.1, 0)) * t
        return UIColor(red: r, green: g, blue: b, alpha: 1)
    }

    static func color(_ f: Double) -> Color { Color(uiColor: uiColor(f)) }

    static var gradient: Gradient { Gradient(stops: stops.map { .init(color: Color(hex: $0.1), location: $0.0) }) }
}

/// A ride's route on a map, coloured by speed (one gradient line per recording segment), with start, finish
/// and top-speed markers. Fits the whole ride on screen.
struct RideMapView: UIViewRepresentable {
    let analysis: RideAnalysis
    var satellite = false
    var interactive = true
    /// Units for the markers' details (tap a marker to see them).
    var metric = false
    /// Bump to re-fit the map to the route.
    var fitTick = 0

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.overrideUserInterfaceStyle = .dark
        map.pointOfInterestFilter = .excludingAll
        map.showsCompass = true
        map.isRotateEnabled = interactive
        map.isScrollEnabled = interactive
        map.isZoomEnabled = interactive
        map.isPitchEnabled = false
        addOverlays(map)
        context.coordinator.fitTick = fitTick
        DispatchQueue.main.async { fit(map, animated: false) }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let config: MKMapConfiguration = satellite ? MKHybridMapConfiguration(elevationStyle: .flat)
                                                   : MKStandardMapConfiguration(emphasisStyle: .muted)
        if (map.preferredConfiguration is MKHybridMapConfiguration) != satellite { map.preferredConfiguration = config }
        if context.coordinator.fitTick != fitTick {
            context.coordinator.fitTick = fitTick
            fit(map, animated: true)
        }
    }

    private func addOverlays(_ map: MKMapView) {
        let s = analysis.track.samples
        let fractions = analysis.colorFractions
        guard s.count >= 2 else { return }
        var start = 0
        for i in 1...s.count where i == s.count || s[i].seg != s[i - 1].seg {
            let range = start..<i
            if range.count >= 2 {
                let coords = range.map { CLLocationCoordinate2D(latitude: s[$0].lat, longitude: s[$0].lon) }
                let line = SpeedPolyline(coordinates: coords, count: coords.count)
                line.fractions = range.map { fractions[$0] }
                map.addOverlay(line, level: .aboveRoads)
            }
            start = i
        }
        let first = s[0], last = s[s.count - 1]
        let startMarker = RideMarker(kind: .start, coordinate: .init(latitude: first.lat, longitude: first.lon))
        startMarker.subtitle = detail([time(first.t), first.batteryPct.map { "battery \($0)%" }])
        let finish = RideMarker(kind: .finish, coordinate: .init(latitude: last.lat, longitude: last.lon))
        finish.subtitle = detail([time(last.t), Units.distance(analysis.distanceKm, metric: metric),
                                  minutes(analysis.movingS), last.batteryPct.map { "battery \($0)%" }])
        map.addAnnotation(startMarker)
        map.addAnnotation(finish)
        if let i = analysis.maxIndex, analysis.maxKmh >= 5 {
            let top = RideMarker(kind: .topSpeed, coordinate: .init(latitude: s[i].lat, longitude: s[i].lon))
            top.subtitle = detail([Units.speed(analysis.maxKmh, metric: metric, decimals: 0), "at " + time(s[i].t)])
            map.addAnnotation(top)
        }
    }

    private func time(_ t: Double) -> String {
        Date(timeIntervalSince1970: t).formatted(date: .omitted, time: .shortened)
    }

    private func minutes(_ s: Double) -> String? {
        guard s >= 60 else { return nil }
        return "\(Int((s / 60).rounded())) min riding"
    }

    private func detail(_ parts: [String?]) -> String { parts.compactMap { $0 }.joined(separator: " · ") }

    private func fit(_ map: MKMapView, animated: Bool) {
        let rect = map.overlays.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
        guard !rect.isNull else { return }
        map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 50, left: 36, bottom: 50, right: 36), animated: animated)
    }

    final class SpeedPolyline: MKPolyline { var fractions: [Double] = [] }

    final class RideMarker: NSObject, MKAnnotation {
        enum Kind { case start, finish, topSpeed }
        let kind: Kind
        let coordinate: CLLocationCoordinate2D
        /// Shown in the callout when the marker is tapped: times, distance, speed, battery.
        var subtitle: String?
        init(kind: Kind, coordinate: CLLocationCoordinate2D) { self.kind = kind; self.coordinate = coordinate }
        var title: String? {
            switch kind { case .start: return "Start"; case .finish: return "Finish"; case .topSpeed: return "Top speed" }
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var fitTick = 0

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? SpeedPolyline else { return MKOverlayRenderer(overlay: overlay) }
            let r = MKGradientPolylineRenderer(polyline: line)
            let n = max(1, line.fractions.count - 1)
            r.setColors(line.fractions.map(RideColors.uiColor),
                        locations: line.fractions.indices.map { CGFloat($0) / CGFloat(n) })
            r.lineWidth = 5
            r.lineCap = .round
            r.lineJoin = .round
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard let m = annotation as? RideMarker else { return nil }
            let v = MKMarkerAnnotationView(annotation: m, reuseIdentifier: nil)
            v.titleVisibility = .hidden
            v.displayPriority = .required
            // Tap a marker for its details (on the full map; the small preview opens the full map instead).
            v.canShowCallout = mapView.isZoomEnabled
            switch m.kind {
            case .start:
                v.markerTintColor = UIColor(Theme.ok); v.glyphImage = UIImage(systemName: "play.fill")
            case .finish:
                v.markerTintColor = UIColor(Theme.text); v.glyphImage = UIImage(systemName: "flag.checkered")
                v.glyphTintColor = .black
            case .topSpeed:
                v.markerTintColor = RideColors.uiColor(1); v.glyphImage = UIImage(systemName: "bolt.fill")
            }
            return v
        }
    }
}

/// A small route outline drawn from a summary (no map tiles), coloured by speed. Used in the rides list.
struct RouteOutline: View {
    let points: [GeoPoint]
    let colors: [Double]

    var body: some View {
        Canvas { ctx, size in
            guard points.count >= 2 else { return }
            let lats = points.map(\.lat), lons = points.map(\.lon)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return }
            // Equirectangular, longitude squeezed by latitude so shapes aren't stretched.
            let k = cos((minLat + maxLat) / 2 * .pi / 180)
            let w = max((maxLon - minLon) * k, 1e-9), h = max(maxLat - minLat, 1e-9)
            let inset: CGFloat = 6
            let scale = min((size.width - 2 * inset) / w, (size.height - 2 * inset) / h)
            let ox = (size.width - w * scale) / 2, oy = (size.height - h * scale) / 2
            func pt(_ p: GeoPoint) -> CGPoint {
                CGPoint(x: ox + (p.lon - minLon) * k * scale, y: oy + (maxLat - p.lat) * scale)
            }
            for i in 1..<points.count {
                var path = Path()
                path.move(to: pt(points[i - 1])); path.addLine(to: pt(points[i]))
                let c = i < colors.count ? colors[i] : 0.5
                ctx.stroke(path, with: .color(RideColors.color(c)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            }
            let s = pt(points[0])
            ctx.fill(Path(ellipseIn: CGRect(x: s.x - 3.5, y: s.y - 3.5, width: 7, height: 7)), with: .color(Theme.ok))
        }
    }
}
