import SwiftUI
import MapKit
import NaveeCore

// MARK: - Place filters

/// A kind of place to look for on the Navigate map: somewhere people ride a scooter to.
struct POIFilter: Identifiable, Hashable {
    let id: String
    let label: String
    let symbol: String
    /// What's typed into Apple's search alongside the category filter.
    let query: String
    /// Apple place categories to keep (empty = rely on the query alone, e.g. ice cream or bike shops).
    let categories: [MKPointOfInterestCategory]

    static func == (a: POIFilter, b: POIFilter) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    struct Group: Identifiable {
        let title: String
        let filters: [POIFilter]
        var id: String { title }
    }

    static let coffee = POIFilter(id: "coffee", label: "Coffee", symbol: "cup.and.saucer.fill", query: "Coffee", categories: [.cafe])
    static let food = POIFilter(id: "food", label: "Restaurants", symbol: "fork.knife", query: "Restaurants", categories: [.restaurant])
    static let parks = POIFilter(id: "parks", label: "Parks", symbol: "tree.fill", query: "Park", categories: [.park, .nationalPark])
    static let beaches = POIFilter(id: "beaches", label: "Beaches", symbol: "beach.umbrella.fill", query: "Beach", categories: [.beach])
    static let trails = POIFilter(id: "trails", label: "Trails", symbol: "figure.hiking", query: "Trail", categories: [.hiking, .park, .nationalPark])

    /// Shown as chips; everything is in the menu.
    static let quick: [POIFilter] = [coffee, food, parks, beaches, trails]

    static let groups: [Group] = [
        Group(title: "Eat and drink", filters: [
            coffee,
            POIFilter(id: "bakery", label: "Bakeries", symbol: "birthday.cake.fill", query: "Bakery", categories: [.bakery]),
            POIFilter(id: "icecream", label: "Ice cream", symbol: "snowflake", query: "Ice cream", categories: []),
            food,
            POIFilter(id: "brewery", label: "Breweries and wineries", symbol: "mug.fill", query: "Brewery",
                      categories: [.brewery, .winery, .distillery]),
        ]),
        Group(title: "Outdoors", filters: [
            parks, beaches, trails,
            POIFilter(id: "marina", label: "Lakefronts and marinas", symbol: "sailboat.fill", query: "Marina", categories: [.marina]),
            POIFilter(id: "skate", label: "Skate parks", symbol: "figure.skateboarding", query: "Skate park", categories: [.skatePark]),
            POIFilter(id: "zoo", label: "Zoos and aquariums", symbol: "pawprint.fill", query: "Zoo", categories: [.zoo, .aquarium]),
            POIFilter(id: "camp", label: "Campgrounds", symbol: "tent.fill", query: "Campground", categories: [.campground]),
        ]),
        Group(title: "Things to do", filters: [
            POIFilter(id: "sights", label: "Landmarks", symbol: "building.columns.fill", query: "Landmarks",
                      categories: [.landmark, .nationalMonument, .castle, .fortress]),
            POIFilter(id: "museum", label: "Museums", symbol: "photo.artframe", query: "Museum", categories: [.museum, .planetarium]),
            POIFilter(id: "movies", label: "Movies", symbol: "film.fill", query: "Movie theater", categories: [.movieTheater]),
            POIFilter(id: "music", label: "Live music and theater", symbol: "music.mic", query: "Live music",
                      categories: [.musicVenue, .theater]),
            POIFilter(id: "minigolf", label: "Mini golf", symbol: "figure.golf", query: "Mini golf", categories: [.miniGolf]),
            POIFilter(id: "bowling", label: "Bowling", symbol: "figure.bowling", query: "Bowling", categories: [.bowling]),
            POIFilter(id: "fun", label: "Amusement parks and fairs", symbol: "ferriswheel", query: "Amusement park",
                      categories: [.amusementPark, .fairground]),
            POIFilter(id: "stadium", label: "Stadiums", symbol: "sportscourt.fill", query: "Stadium", categories: [.stadium]),
            POIFilter(id: "library", label: "Libraries", symbol: "books.vertical.fill", query: "Library", categories: [.library]),
        ]),
        Group(title: "Errands and getting around", filters: [
            POIFilter(id: "grocery", label: "Groceries", symbol: "cart.fill", query: "Grocery", categories: [.foodMarket]),
            POIFilter(id: "pharmacy", label: "Pharmacies", symbol: "cross.case.fill", query: "Pharmacy", categories: [.pharmacy]),
            POIFilter(id: "shops", label: "Shopping", symbol: "bag.fill", query: "Shopping", categories: [.store]),
            POIFilter(id: "gym", label: "Gyms", symbol: "dumbbell.fill", query: "Gym", categories: [.fitnessCenter]),
            POIFilter(id: "atm", label: "ATMs and banks", symbol: "banknote.fill", query: "ATM", categories: [.atm, .bank]),
            POIFilter(id: "transit", label: "Train and bus stations", symbol: "tram.fill", query: "Station", categories: [.publicTransport]),
            POIFilter(id: "campus", label: "Colleges", symbol: "graduationcap.fill", query: "College", categories: [.university]),
            POIFilter(id: "bikeshop", label: "Bike and scooter shops", symbol: "wrench.and.screwdriver.fill",
                      query: "Bike shop", categories: []),
            POIFilter(id: "restroom", label: "Restrooms", symbol: "toilet.fill", query: "Restroom", categories: [.restroom]),
        ]),
    ]
}

/// One place on the map from a filter search (or a dropped pin), with how the range looks to it.
struct MapPlace: Identifiable, Equatable {
    let item: MKMapItem
    var filter: POIFilter?
    var status: ReachStatus?

    var id: String {
        let c = item.placemark.coordinate
        return "\(item.name ?? "")|\(String(format: "%.5f,%.5f", c.latitude, c.longitude))"
    }
    var coordinate: CLLocationCoordinate2D { item.placemark.coordinate }
    static func == (a: MapPlace, b: MapPlace) -> Bool { a.id == b.id && a.status == b.status && a.filter == b.filter }
}

/// A place the rider tapped or searched for, shown in the place card.
struct PickedPlace: Identifiable, Equatable {
    var item: MKMapItem
    /// Tapped on the map (the map already highlights it), as opposed to picked from search or long-press.
    var fromMap: Bool
    var subtitle: String = ""

    var id: String {
        let c = item.placemark.coordinate
        return "\(item.name ?? "")|\(String(format: "%.5f,%.5f", c.latitude, c.longitude))"
    }
    var coordinate: CLLocationCoordinate2D { item.placemark.coordinate }
    var name: String { item.name ?? "Dropped pin" }
    static func == (a: PickedPlace, b: PickedPlace) -> Bool { a.id == b.id && a.subtitle == b.subtitle }
}

/// Category search in the part of the map on screen.
@MainActor
final class POISearch: ObservableObject {
    @Published var active: POIFilter?
    @Published private(set) var items: [MKMapItem] = []
    @Published private(set) var loading = false
    /// The region the current results came from (to offer "Search this area" after panning away).
    @Published private(set) var searchedRegion: MKCoordinateRegion?
    private var task: Task<Void, Never>?

    func toggle(_ f: POIFilter, region: MKCoordinateRegion?) {
        if active == f { clear(); return }
        active = f
        search(in: region)
    }

    func clear() {
        task?.cancel(); task = nil
        active = nil; items = []; searchedRegion = nil; loading = false
    }

    func search(in region: MKCoordinateRegion?) {
        guard let f = active, let region else { return }
        task?.cancel()
        loading = true
        task = Task {
            let req = MKLocalSearch.Request()
            req.naturalLanguageQuery = f.query
            req.resultTypes = .pointOfInterest
            req.pointOfInterestFilter = f.categories.isEmpty ? nil : MKPointOfInterestFilter(including: f.categories)
            req.region = region
            let response = try? await MKLocalSearch(request: req).start()
            guard !Task.isCancelled else { return }
            self.items = response?.mapItems ?? []
            self.searchedRegion = region
            self.loading = false
        }
    }

    /// Whether the map has moved far enough from the searched area to offer searching again.
    func isStale(for region: MKCoordinateRegion?) -> Bool {
        guard active != nil, let a = searchedRegion, let b = region else { return false }
        let moved = abs(a.center.latitude - b.center.latitude) > a.span.latitudeDelta * 0.35
            || abs(a.center.longitude - b.center.longitude) > a.span.longitudeDelta * 0.35
        let zoomed = b.span.latitudeDelta > a.span.latitudeDelta * 1.8 || b.span.latitudeDelta < a.span.latitudeDelta / 1.8
        return moved || zoomed
    }
}

// MARK: - The map

/// The Navigate screen's map (MKMapView, so Apple's own places are tappable): the reach shape around the
/// rider, filter results coloured by range, a dropped pin, and the planned route during preview.
struct ExploreMapView: UIViewRepresentable {
    var reach: ReachMap?
    var roundTrip: Bool
    var places: [MapPlace]
    var activeFilter: POIFilter?
    var picked: PickedPlace?
    var route: PlannedRoute?
    var emptyAtM: Double?
    var satellite: Bool
    /// Bump to frame the reach shape (or the rider) again.
    var recenterTick: Int
    var origin: CLLocationCoordinate2D?
    var showOriginMarker: Bool
    var originTitle: String = "Start"
    /// How much of the bottom the panel covers, so a route is framed above it (refits when it changes).
    var bottomInset: CGFloat = 300
    var onPick: (PickedPlace) -> Void
    var onLongPress: (CLLocationCoordinate2D) -> Void
    var onRegionChange: (MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.isPitchEnabled = false
        map.overrideUserInterfaceStyle = .dark
        map.selectableMapFeatures = [.pointsOfInterest]
        map.register(MKMarkerAnnotationView.self, forAnnotationViewWithReuseIdentifier: "place")
        if let origin {
            map.region = MKCoordinateRegion(center: origin, latitudinalMeters: 8000, longitudinalMeters: 8000)
            context.coordinator.framedOrigin = true
        } else {
            map.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 41.97, longitude: -88.04),
                                            span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2))
        }
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.longPress(_:)))
        press.minimumPressDuration = 0.45
        map.addGestureRecognizer(press)
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let c = context.coordinator
        c.parent = self

        // Map style. Filtered categories are hidden from Apple's own labels so pins don't double up.
        let styleKey = "\(satellite)-\(activeFilter?.id ?? "")"
        if styleKey != c.styleKey {
            c.styleKey = styleKey
            let filter = activeFilter.flatMap { $0.categories.isEmpty ? nil : MKPointOfInterestFilter(excluding: $0.categories) } ?? .includingAll
            if satellite {
                let cfg = MKHybridMapConfiguration(elevationStyle: .flat)
                cfg.pointOfInterestFilter = filter
                map.preferredConfiguration = cfg
            } else {
                let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
                cfg.pointOfInterestFilter = filter
                map.preferredConfiguration = cfg
            }
        }

        // Overlays: the route during preview, otherwise the reach shape.
        let overlayKey: String
        if let route {
            overlayKey = "route-\(route.id)-\(emptyAtM.map { Int($0 / 50) } ?? -1)"
        } else if let reach {
            overlayKey = "reach-\(roundTrip)-\(reach.hashKey)"
        } else {
            overlayKey = "none"
        }
        // The panel grew or shrank over a route (collapsed or expanded): frame the route again above it.
        if let route, overlayKey == c.overlayKey, c.lastInset != bottomInset {
            fit(map, rect: route.polyline.boundingMapRect, animated: true)
        }
        c.lastInset = bottomInset
        if overlayKey != c.overlayKey {
            c.overlayKey = overlayKey
            map.removeOverlays(map.overlays)
            map.removeAnnotations(map.annotations.filter { $0 is RouteMarker })
            if let route {
                addRoute(route, to: map)
                fit(map, rect: route.polyline.boundingMapRect, animated: true)
            } else if let reach {
                let pts = reach.polygon(roundTrip: roundTrip).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                if pts.count >= 3 {
                    let poly = ReachPolygon(coordinates: pts, count: pts.count)
                    poly.provisional = reach.isProvisional
                    poly.setDiscs(reach.corridor(roundTrip: roundTrip))
                    map.addOverlay(poly, level: .aboveRoads)
                    // Frame the shape the first time it appears around a spot (and on recenter), not on every
                    // slider move.
                    if c.framedReachOrigin != reach.origin, picked == nil {
                        c.framedReachOrigin = reach.origin
                        fit(map, rect: poly.boundingMapRect, animated: true)
                    }
                }
            }
        }

        // Place pins from the filter search, plus the searched-for / dropped place.
        let placeKey = places.map { place -> String in
            let status = place.status.map { String(describing: $0) } ?? ""
            return place.id + status
        }.joined(separator: ";") + "|" + (picked.flatMap { $0.fromMap ? nil : $0.id } ?? "")
        if placeKey != c.placeKey {
            c.placeKey = placeKey
            map.removeAnnotations(map.annotations.filter { $0 is PlaceAnnotation })
            var anns = places.map { PlaceAnnotation(place: $0, pinned: false) }
            if let picked, !picked.fromMap, !places.contains(where: { $0.id == picked.id }) {
                anns.append(PlaceAnnotation(place: MapPlace(item: picked.item), pinned: true))
            }
            map.addAnnotations(anns)
            if let picked, !picked.fromMap, let a = anns.first(where: { $0.placeID == picked.id }) {
                map.selectAnnotation(a, animated: true)
            }
        }

        // Card closed: clear the map's selection too.
        if picked == nil, !c.pendingLookup, !map.selectedAnnotations.isEmpty {
            for a in map.selectedAnnotations { map.deselectAnnotation(a, animated: true) }
        }
        // A place picked from search: bring it on screen.
        if let picked, picked.id != c.shownPickID {
            c.shownPickID = picked.id
            if !picked.fromMap, !map.visibleMapRect.contains(MKMapPoint(picked.coordinate)) {
                map.setCenter(picked.coordinate, animated: true)
            }
        } else if picked == nil {
            c.shownPickID = nil
        }

        // Demo rider (no GPS on the simulator): mark where ranges start.
        if showOriginMarker, let origin {
            if c.originMarker == nil { c.originMarker = OriginMarker(); map.addAnnotation(c.originMarker!) }
            c.originMarker!.coordinate = origin
            c.originMarker!.title = originTitle
        } else if let m = c.originMarker {
            map.removeAnnotation(m); c.originMarker = nil
        }

        if c.lastRecenter != recenterTick {
            c.lastRecenter = recenterTick
            if let poly = map.overlays.first(where: { $0 is MKPolygon }) {
                fit(map, rect: poly.boundingMapRect, animated: true)
            } else if let origin {
                map.setRegion(MKCoordinateRegion(center: origin, latitudinalMeters: 8000, longitudinalMeters: 8000), animated: true)
            }
        }
        if let origin {
            // First fix, or a new start point somewhere else: go there while its range loads.
            let moved = c.lastOrigin.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude)
                .distance(from: CLLocation(latitude: origin.latitude, longitude: origin.longitude)) > 1500 } ?? false
            if !c.framedOrigin || moved {
                map.setRegion(MKCoordinateRegion(center: origin, latitudinalMeters: 8000, longitudinalMeters: 8000),
                              animated: c.framedOrigin)
                c.framedOrigin = true
            }
            c.lastOrigin = origin
        }
    }

    private func addRoute(_ route: PlannedRoute, to map: MKMapView) {
        let path = route.path
        let split = emptyAtM.map { min($0, path.lengthM) } ?? path.lengthM
        let reach = coords(path, from: 0, to: split)
        if reach.count >= 2 { map.addOverlay(RouteMapView.Tagged(coordinates: reach, count: reach.count, tag: .reachable)) }
        if split < path.lengthM {
            let rest = coords(path, from: split, to: path.lengthM)
            if rest.count >= 2 { map.addOverlay(RouteMapView.Tagged(coordinates: rest, count: rest.count, tag: .unreachable)) }
            if let p = path.point(atDistance: split) {
                let m = RouteMarker(kind: .empty)
                m.coordinate = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
                map.addAnnotation(m)
            }
        }
        let dest = RouteMarker(kind: .destination)
        dest.coordinate = route.destination.placemark.coordinate
        map.addAnnotation(dest)
        for (i, stop) in route.stops.enumerated() {
            let m = RouteMarker(kind: .stop(i + 1))
            m.coordinate = stop.placemark.coordinate
            map.addAnnotation(m)
        }
    }

    private func coords(_ path: RoutePath, from a: Double, to b: Double) -> [CLLocationCoordinate2D] {
        var out: [CLLocationCoordinate2D] = []
        if let p = path.point(atDistance: a) { out.append(.init(latitude: p.lat, longitude: p.lon)) }
        for (i, d) in path.cumulativeM.enumerated() where d > a && d < b {
            out.append(.init(latitude: path.points[i].lat, longitude: path.points[i].lon))
        }
        if let p = path.point(atDistance: b) { out.append(.init(latitude: p.lat, longitude: p.lon)) }
        return out
    }

    /// Fit a rect above the bottom panel.
    private func fit(_ map: MKMapView, rect: MKMapRect, animated: Bool) {
        map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 90, left: 30, bottom: bottomInset, right: 30), animated: animated)
    }

    // MARK: Annotations

    final class PlaceAnnotation: MKPointAnnotation {
        let place: MapPlace
        let pinned: Bool
        var placeID: String { place.id }
        init(place: MapPlace, pinned: Bool) {
            self.place = place; self.pinned = pinned
            super.init()
            coordinate = place.coordinate
            title = place.item.name
        }
    }

    final class RouteMarker: MKPointAnnotation {
        enum Kind { case destination, empty, stop(Int) }
        let kind: Kind
        init(kind: Kind) { self.kind = kind; super.init() }
    }

    final class OriginMarker: MKPointAnnotation {}

    /// The reach outline plus the streets beside the routes (discs along each route, as wide as its spare
    /// charge rides). Drawn as one shape so overlaps don't darken.
    final class ReachPolygon: MKPolygon {
        var provisional = false
        private(set) var discs: [(center: MKMapPoint, radius: Double)] = []
        private var discBounds = MKMapRect.null

        func setDiscs(_ list: [ReachMap.Disc]) {
            discs = list.map { d in
                let c = MKMapPoint(CLLocationCoordinate2D(latitude: d.point.lat, longitude: d.point.lon))
                return (c, d.radiusM * MKMapPointsPerMeterAtLatitude(d.point.lat))
            }
            discBounds = discs.reduce(MKMapRect.null) { r, d in
                r.union(MKMapRect(x: d.center.x - d.radius, y: d.center.y - d.radius, width: d.radius * 2, height: d.radius * 2))
            }
        }

        override var boundingMapRect: MKMapRect { super.boundingMapRect.union(discBounds) }
    }

    final class ReachRenderer: MKPolygonRenderer {
        var areaColor = UIColor.clear

        override func draw(_ mapRect: MKMapRect, zoomScale: MKZoomScale, in context: CGContext) {
            if let poly = polygon as? ReachPolygon {
                // Fill the outline and every disc opaque in a layer, then lay the layer down once at the fill's
                // transparency.
                var alpha: CGFloat = 0
                let solid = areaColor.withAlphaComponent(1)
                areaColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
                context.saveGState()
                context.setAlpha(alpha)
                context.beginTransparencyLayer(auxiliaryInfo: nil)
                context.setFillColor(solid.cgColor)
                if path == nil { createPath() }
                if let path { context.addPath(path); context.fillPath() }
                let visible = mapRect.insetBy(dx: -mapRect.width * 0.5, dy: -mapRect.height * 0.5)
                for d in poly.discs {
                    let box = MKMapRect(x: d.center.x - d.radius, y: d.center.y - d.radius, width: d.radius * 2, height: d.radius * 2)
                    guard box.intersects(visible) else { continue }
                    context.fillEllipse(in: rect(for: box))
                }
                context.endTransparencyLayer()
                context.restoreGState()
            }
            super.draw(mapRect, zoomScale: zoomScale, in: context)   // the outline (fillColor is nil)
        }
    }

    // MARK: Coordinator

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ExploreMapView
        var styleKey = ""
        var overlayKey = ""
        var lastInset: CGFloat = 0
        var placeKey = ""
        var framedReachOrigin: GeoPoint?
        var framedOrigin = false
        var lastOrigin: CLLocationCoordinate2D?
        var lastRecenter = 0
        var shownPickID: String?
        var originMarker: OriginMarker?
        /// Looking up an Apple place the rider just tapped; don't clear the map's selection meanwhile.
        var pendingLookup = false

        init(parent: ExploreMapView) {
            self.parent = parent
            self.lastRecenter = parent.recenterTick
        }

        @objc func longPress(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let map = g.view as? MKMapView else { return }
            let coord = map.convert(g.location(in: map), toCoordinateFrom: map)
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            parent.onLongPress(coord)
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            let region = mapView.region
            DispatchQueue.main.async { self.parent.onRegionChange(region) }
        }

        func mapView(_ mapView: MKMapView, didSelect annotation: MKAnnotation) {
            if let feature = annotation as? MKMapFeatureAnnotation {
                // One of Apple's own places: look it up for its name and address.
                pendingLookup = true
                MKMapItemRequest(mapFeatureAnnotation: feature).getMapItem { item, _ in
                    DispatchQueue.main.async {
                        self.pendingLookup = false
                        guard let item else { return }
                        self.parent.onPick(PickedPlace(item: item, fromMap: true, subtitle: Self.subtitle(item)))
                    }
                }
            } else if let a = annotation as? PlaceAnnotation, !a.pinned {
                parent.onPick(PickedPlace(item: a.place.item, fromMap: true, subtitle: Self.subtitle(a.place.item)))
            }
        }

        static func subtitle(_ item: MKMapItem) -> String {
            let p = item.placemark
            let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
            return [street.isEmpty ? nil : street, p.locality].compactMap { $0 }.joined(separator: ", ")
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let poly = overlay as? MKPolygon {
                // Straight-line estimate (real roads still loading): fainter, dotted.
                let provisional = (poly as? ReachPolygon)?.provisional ?? false
                let r = ReachRenderer(polygon: poly)
                r.areaColor = UIColor(Theme.accent).withAlphaComponent(provisional ? 0.06 : 0.13)
                r.fillColor = nil
                r.strokeColor = UIColor(Theme.accent).withAlphaComponent(provisional ? 0.45 : 0.85)
                r.lineWidth = 2
                if provisional { r.lineDashPattern = [2, 6] } else if parent.roundTrip { r.lineDashPattern = [8, 6] }
                return r
            }
            if let line = overlay as? RouteMapView.Tagged {
                let r = MKPolylineRenderer(polyline: line)
                r.lineWidth = 6
                r.lineCap = .round
                switch line.tag {
                case .reachable: r.strokeColor = UIColor(Theme.blue)
                case .unreachable: r.strokeColor = UIColor(Theme.danger); r.lineDashPattern = [2, 10]
                }
                return r
            }
            return MKOverlayRenderer(overlay: overlay)
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation || annotation is MKMapFeatureAnnotation { return nil }
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: "place", for: annotation) as! MKMarkerAnnotationView
            v.displayPriority = .defaultHigh
            v.titleVisibility = .adaptive
            v.canShowCallout = false
            v.glyphText = nil
            switch annotation {
            case let a as PlaceAnnotation:
                v.glyphImage = UIImage(systemName: a.pinned ? "mappin" : (a.place.filter?.symbol ?? "mappin"))
                v.markerTintColor = a.pinned ? UIColor(Theme.accent) : Self.color(a.place.status)
                v.displayPriority = a.pinned ? .required : .defaultHigh
            case let m as RouteMarker:
                v.titleVisibility = .hidden
                v.displayPriority = .required
                switch m.kind {
                case .destination: v.glyphImage = UIImage(systemName: "flag.checkered"); v.markerTintColor = UIColor(Theme.ok)
                case .empty: v.glyphImage = UIImage(systemName: "bolt.slash.fill"); v.markerTintColor = UIColor(Theme.danger)
                case .stop(let n): v.glyphImage = nil; v.glyphText = "\(n)"; v.markerTintColor = UIColor(Theme.blue)
                }
            case is OriginMarker:
                v.glyphImage = UIImage(systemName: "scooter"); v.markerTintColor = UIColor(Theme.accent)
                v.titleVisibility = .visible
                v.displayPriority = .required
            default:
                break
            }
            return v
        }

        static func color(_ status: ReachStatus?) -> UIColor {
            switch status {
            case .roundTrip: return UIColor(Theme.accent)
            case .oneWay: return UIColor(Theme.orange)
            case .outOfRange: return UIColor(Theme.dim)
            case nil: return UIColor(Theme.blue)
            }
        }
    }
}

extension ReachMap {
    /// Cheap identity for "did the shape change?" in the map's update pass.
    var hashKey: String {
        let r = oneWayRadiusM.reduce(0, +), t = roundTripRadiusM.reduce(0, +)
        return "\(origin.lat),\(origin.lon),\(Int(r)),\(Int(t)),\(roadRays)"
    }
}
