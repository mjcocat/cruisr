import Foundation
import Combine
import CoreLocation
import MapKit
import AVFoundation
import UIKit
import UserNotifications
import NaveeCore

/// Rider-adjustable range settings, persisted. Speeds/weights are stored metric; the UI converts.
struct RangeSettings: Equatable {
    var riderKg: Double = 80
    var cruiseKmh: Double = 25
    var reservePercent: Double = 5
    var bufferPercent: Double = 10
    var voice = true
    /// AVSpeechSynthesisVoice identifier; empty = best quality voice installed for the device language.
    var voiceID = ""
    /// What planned routes prefer: bike paths and trails, roads, or footpaths.
    var routePreference: RoutePreference = .bikePaths
    /// Of Apple's alternatives, take the one with the least climbing unless it's much longer.
    var fewerHills = false

    private static let d = UserDefaults.standard
    static func load() -> RangeSettings {
        var s = RangeSettings()
        if d.object(forKey: "range.riderKg") != nil { s.riderKg = d.double(forKey: "range.riderKg") }
        if d.object(forKey: "range.cruiseKmh") != nil { s.cruiseKmh = d.double(forKey: "range.cruiseKmh") }
        if d.object(forKey: "range.reserve") != nil { s.reservePercent = d.double(forKey: "range.reserve") }
        if d.object(forKey: "range.buffer") != nil { s.bufferPercent = d.double(forKey: "range.buffer") }
        if d.object(forKey: "range.voice") != nil { s.voice = d.bool(forKey: "range.voice") }
        s.voiceID = d.string(forKey: "range.voiceID") ?? ""
        s.routePreference = d.string(forKey: "route.preference").flatMap(RoutePreference.init(rawValue:)) ?? .bikePaths
        s.fewerHills = d.bool(forKey: "route.fewerHills")
        return s
    }
    func save() {
        let d = Self.d
        d.set(riderKg, forKey: "range.riderKg"); d.set(cruiseKmh, forKey: "range.cruiseKmh")
        d.set(reservePercent, forKey: "range.reserve"); d.set(bufferPercent, forKey: "range.buffer")
        d.set(voice, forKey: "range.voice"); d.set(voiceID, forKey: "range.voiceID")
        d.set(routePreference.rawValue, forKey: "route.preference"); d.set(fewerHills, forKey: "route.fewerHills")
    }

    static func learnedFactor(model: Int) -> Double {
        let v = d.double(forKey: "range.learned.\(model)")
        return v > 0 ? v : 1.0
    }
    static func setLearnedFactor(_ k: Double, model: Int) { d.set(k, forKey: "range.learned.\(model)") }
}

/// The last battery reading Cruisr saw from each scooter, kept across launches so Navigate can plan with it
/// while the scooter is off or out of range ("last reading, 2 hr. ago").
struct LastKnownPack: Codable, Equatable {
    var percent: Double
    var healthPercent: Double?
    var temperatureC: Double?
    var modelID: Int
    var date: Date
    /// The scooter's Range estimate preference at that reading (nil from before Cruisr recorded it).
    var rangeAlgorithmRaw: Int? = nil

    var pack: PackState { PackState(percent: percent, healthPercent: healthPercent, temperatureC: temperatureC) }

    /// Keyed by scooter serial ("" = a reading from before serials were recorded).
    private static let key = "nav.lastKnownPacks"
    static func loadAll() -> [String: LastKnownPack] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let all = try? JSONDecoder().decode([String: LastKnownPack].self, from: data) else { return [:] }
        return all
    }
    static func saveAll(_ all: [String: LastKnownPack]) {
        if let data = try? JSONEncoder().encode(all) { UserDefaults.standard.set(data, forKey: key) }
    }
}

/// A planning start point other than the rider's location.
struct PlanStart: Equatable {
    var name: String
    var lat: Double
    var lon: Double
}

/// A range alert ready to show.
struct RangeBanner: Identifiable, Equatable {
    let id = UUID()
    let alert: RangeAlert
    let title: String
    let detail: String
    var severity: Int {
        switch alert { case .recovered: return 0; case .tight: return 1; case .slowDown: return 2; case .cannotReach: return 3 }
    }
}

/// Owns a navigation: planning, GPS map-matching, guidance prompts, the live energy forecast, and alerts.
/// Lives at app level so a Bluetooth drop (which sends the UI back to the connect screen) never kills an
/// active navigation — it carries on with GPS and the last battery reading.
@MainActor
final class NavigationSession: NSObject, ObservableObject {
    enum Phase: Equatable { case idle, planning, preview, navigating, arrived }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var route: PlannedRoute?
    /// Stops on the way to the destination, in riding order (multi-stop routes). Set while previewing.
    @Published private(set) var stops: [MKMapItem] = []
    /// Most stops a route can have (each leg is a separate Apple Maps request).
    static let maxStops = 5
    /// The destination being planned to (ahead of `route` while a replan runs).
    @Published private(set) var planDestination: MKMapItem?
    /// A previewed route is being planned again (stops reordered, a stop added, a preference changed): the
    /// preview stays on screen showing the new order until the new route arrives.
    @Published private(set) var replanning = false
    /// Bumped by every plan and by closing the preview, so a slower earlier plan never lands on top.
    private var planGeneration = 0
    @Published private(set) var forecast: RangeForecast?
    @Published private(set) var roundTripArrival: Double?
    @Published private(set) var guidance: GuidanceUpdate?
    @Published private(set) var banner: RangeBanner?
    @Published private(set) var weather: RideWeather?
    @Published private(set) var userCoordinate: CLLocationCoordinate2D?
    @Published private(set) var riderCoordinate: CLLocationCoordinate2D?   // map-matched (demo: simulated)
    @Published private(set) var progressM: Double = 0
    @Published private(set) var liveCruiseKmh: Double?
    @Published private(set) var usingStalePack = false
    @Published var error: String?
    @Published var settings = RangeSettings.load() {
        didSet {
            guard settings != oldValue else { return }
            settings.save(); voice.voiceIdentifier = settings.voiceID
            // A different kind of route: plan the previewed one again (same stops, same destination).
            if settings.routePreference != oldValue.routePreference || settings.fewerHills != oldValue.fewerHills,
               phase == .preview, let dest = planDestination ?? route?.destination {
                planRoute(to: dest, via: stops)
                return
            }
            refreshPreview(); recomputeReach()
        }
    }
    /// The Navigate map's battery slider: plan with this % instead of the scooter's ("what if I charge to
    /// 90%?"). nil = use the scooter's live or last-known reading. Cleared when navigation starts.
    @Published var whatIfPercent: Double? = nil {
        didSet {
            guard whatIfPercent != oldValue else { return }
            refreshPreview(); recomputeReach()
        }
    }
    /// The reach shape around the rider for the Navigate map (one way and round trip).
    @Published private(set) var reach: ReachMap?
    @Published private(set) var reachLoading = false
    /// Directions checked along real roads so far (of `roadRayTotal`); the rest are straight-line estimates.
    @Published private(set) var roadRaysDone = 0
    /// Whether the road rays are bike routes (iOS 26+: bike paths and trails) or roads avoiding highways.
    @Published private(set) var roadRaysAreBike = false
    /// The last reading seen from each real scooter, by serial (persisted).
    @Published private(set) var lastKnownPacks: [String: LastKnownPack] = LastKnownPack.loadAll()
    /// A start point chosen on the map ("I'll take the scooter to the city and ride from there"). nil = here.
    @Published var customStart: PlanStart? = nil {
        didSet {
            guard customStart != oldValue else { return }
            if phase == .preview || phase == .planning { cancelPreview() }
            loadReach()
        }
    }
    /// The scooter Navigate plans for, chosen on the map screen. nil = automatic (the connected one, else
    /// "my scooter", else the one seen most recently).
    @Published var planSerial: String? = nil {
        didSet {
            guard planSerial != oldValue else { return }
            whatIfPercent = nil
            refreshPreview(); loadReach()
        }
    }

    var isNavigating: Bool { phase == .navigating || phase == .arrived }
    var metric: Bool { vm?.useMetric ?? false }

    /// The saved scooter Navigate is planning for (nil in demo mode or before any scooter is saved).
    var planScooter: SavedScooter? {
        guard let vm, !vm.isDemo else { return nil }
        if let s = planSerial, let found = vm.savedScooters.first(where: { $0.serial == s }) { return found }
        if let c = vm.currentSaved { return c }
        if let m = vm.myScooter { return m }
        let recent = lastKnownPacks.filter { !$0.key.isEmpty }.max { $0.value.date < $1.value.date }?.key
        return vm.savedScooters.first { $0.serial == recent } ?? vm.savedScooters.first
    }

    /// Whether the scooter being planned for is the one connected right now (so live readings apply).
    var planningConnected: Bool {
        guard let vm, vm.readings.batteryPercent != nil else { return false }
        if vm.isDemo { return true }
        guard let target = planScooter else { return true }
        return vm.currentSaved?.serial == target.serial
    }

    /// The last reading of the scooter being planned for.
    var lastKnown: LastKnownPack? {
        if let s = planScooter?.serial { return lastKnownPacks[s] }
        return lastKnownPacks.values.max { $0.date < $1.date }
    }

    /// The model used for the energy model: while riding, the connected scooter; while planning, the chosen one.
    var modelID: Int {
        if isNavigating || planningConnected, let id = vm?.advertisedID, id != 0 { return id }
        if let m = planScooter?.modelID, m != 0 { return m }
        if let id = vm?.advertisedID, id != 0 { return id }
        return lastKnown?.modelID ?? 0
    }
    var learnedFactor: Double { RangeSettings.learnedFactor(model: modelID) }

    private weak var vm: ScooterViewModel?
    private let location = CLLocationManager()
    private let voice = VoiceGuide()
    private var tracker: GuidanceTracker?
    private var monitor = RangeAlertMonitor()
    private var meter: TripEnergyMeter?
    private var lastPack: PackState?
    private var lastMatchAlong: Double = 0
    private var lastFixTime: Date?
    private var tick: Timer?
    private var startTime = Date()
    private var lastReroute = Date.distantPast
    private var cancellables: Set<AnyCancellable> = []
    private var reachGrid: ReachGrid?
    private var reachTask: Task<Void, Never>?
    private var reachTaskOrigin: GeoPoint?
    private var roadProfiles: [Int: ReachProfile] = [:]
    /// Rays already asked about (including ones that failed, so they aren't retried on every visit).
    private var roadAttempted: Set<Int> = []
    /// How far out each direction's route was aimed (a route is aimed just past the reach it needs to show,
    /// and re-fetched further out when more battery needs more road).
    private var roadAim: [Int: Double] = [:]
    /// Directions that couldn't be routed, with Apple's reason (tried again next time the map opens).
    private var roadFailed: [Int: String] = [:]
    private var roadTerrainMissing = false
    private var roadTask: Task<Void, Never>? { didSet { roadRaysRunning = roadTask != nil } }
    var roadRayTotal: Int { reachGrid?.rays ?? 24 }
    /// Real-road routes are being fetched.
    @Published private(set) var roadRaysRunning = false
    /// Why some directions have no real route yet ("3 directions: Directions Not Available"), else nil.
    @Published private(set) var roadIssue: String?

    override init() {
        super.init()
        lastPack = lastKnownPacks.values.max { $0.date < $1.date }?.pack
        location.delegate = self
        location.activityType = .otherNavigation
        useBrowsingAccuracy()
        voice.voiceIdentifier = settings.voiceID
    }

    /// A screen that shows the rider on the map wants location (Map tab, range card). Counted so two screens
    /// can both ask, and GPS stops when the last one leaves.
    private var locationUsers: Set<String> = []
    private var locationRequests: Int { locationUsers.count }

    /// Stop GPS when we're only browsing (saves battery and stops needless screen updates).
    func stopLocationIfIdle(for user: String = "map") {
        locationUsers.remove(user)
        if !isNavigating, locationUsers.isEmpty { location.stopUpdatingLocation() }
    }

    /// Browsing the map needs to know roughly where the rider is, not every metre: ten-metre accuracy and a fix
    /// every 20 m move, which lets iOS keep the GPS mostly off. Navigation turns it all the way up.
    private func useBrowsingAccuracy() {
        location.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        location.distanceFilter = 20
    }

    private func useNavigationAccuracy() {
        location.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        location.distanceFilter = kCLDistanceFilterNone
    }

    func previewVoice() { voice.say("In a quarter mile, turn left onto N Michigan Ave.") }

    func attach(_ vm: ScooterViewModel) {
        guard self.vm !== vm else { return }
        self.vm = vm
        vm.$readings.receive(on: RunLoop.main).sink { [weak self] r in
            guard let self else { return }
            // The scooter's Range estimate preference changed (here or on another app): plan with it now.
            if r.rangeAlgorithmRaw != nil, r.rangeAlgorithmRaw != self.seenRangeAlgorithmRaw {
                self.seenRangeAlgorithmRaw = r.rangeAlgorithmRaw
                self.refreshPreview(); self.recomputeReach()   // both do nothing until there's something to redo
            }
            guard let p = PackState(r) else { return }
            self.lastPack = p
            self.remember(p)
        }.store(in: &cancellables)
    }

    // MARK: Model

    private var seenRangeAlgorithmRaw: Int?

    /// The planned-for scooter's Range estimate preference (Settings › Preferences), live if it's the connected
    /// one, else from its last reading. The map's range follows it the way the dash's figure does.
    var rangeMode: RangeEstimateMode {
        if isNavigating || planningConnected, let raw = vm?.readings.rangeAlgorithmRaw { return RangeEstimateMode(raw: raw) }
        return RangeEstimateMode(raw: lastKnown?.rangeAlgorithmRaw)
    }

    /// The speed planning assumes: the rider's cruising speed, or the drive mode the Range estimate names.
    var planCruiseKmh: Double {
        let top = (isNavigating || planningConnected) ? vm?.readings.maxSpeedRaw : nil
        return rangeMode.cruiseKmh(riderCruiseKmh: settings.cruiseKmh, topSpeedSettingKmh: top)
    }

    private var planner: RangePlanner {
        var profile = VehicleProfile.defaults(forModel: modelID, riderKg: settings.riderKg)
        profile = profile.adjusted(ratedCapacityAh: vm?.readings.ratedCapacityAh)
        return RangePlanner(model: EnergyModel(profile: profile, learnedFactor: rangeMode.learnedFactor(learnedFactor)),
                            reservePercent: settings.reservePercent, bufferPercent: settings.bufferPercent)
    }

    /// Live battery state; falls back to the last one we saw if the scooter dropped off.
    private var pack: PackState? {
        let live = vm.flatMap { PackState($0.readings) }
        let stale = live == nil && lastPack != nil
        if stale != usingStalePack { usingStalePack = stale }
        return live ?? lastPack
    }

    private var cruiseKmh: Double { liveCruiseKmh ?? planCruiseKmh }

    /// Persist a real reading (not demo) when it changes, or once a minute, for the Navigate map.
    private func remember(_ p: PackState) {
        guard let vm, !vm.isDemo, vm.advertisedID != 0 else { return }
        let serial = vm.currentSaved?.serial ?? ""
        let algo = vm.readings.rangeAlgorithmRaw ?? lastKnownPacks[serial]?.rangeAlgorithmRaw
        if let old = lastKnownPacks[serial], old.percent == p.percent, old.rangeAlgorithmRaw == algo,
           Date().timeIntervalSince(old.date) < 60 { return }
        lastKnownPacks[serial] = LastKnownPack(percent: p.percent, healthPercent: p.healthPercent,
                                               temperatureC: p.temperatureC, modelID: vm.advertisedID, date: Date(),
                                               rangeAlgorithmRaw: algo)
        LastKnownPack.saveAll(lastKnownPacks)
    }

    /// The planned-for scooter's battery % right now: live if it's the connected one, else its last reading.
    var scooterPercent: Double? {
        if planningConnected, let p = vm?.readings.batteryPercent { return Double(p) }
        return lastKnown?.percent
    }

    /// The pack the Navigate map and route preview plan with: the slider's % if moved, on top of the live or
    /// last-known pack. A reading over an hour old says nothing about the pack's temperature on the ride, so
    /// today's air temperature stands in for it.
    var planningPack: PackState? {
        let live = planningConnected ? vm.flatMap { PackState($0.readings) } : nil
        var p: PackState
        if let live {
            p = live
        } else if let known = lastKnown {
            p = known.pack
            if Date().timeIntervalSince(known.date) > 3600, let w = weather { p.temperatureC = w.airTempC }
        } else if let w = whatIfPercent {
            p = PackState(percent: w, temperatureC: weather?.airTempC)
        } else {
            return nil
        }
        if let w = whatIfPercent { p.percent = w }
        return p
    }

    // MARK: Reach (Navigate map)

    /// Fetch terrain and weather around the rider once (again only after moving more than ~1.5 km or when the
    /// grid is too small), then compute the reach shape. Cheap to call often.
    func loadReach() {
        guard !isNavigating, let o = planOrigin, let pack = planningPack else { return }
        let origin = GeoPoint(lat: o.latitude, lon: o.longitude)
        let reachPlanner = ReachPlanner(model: planner.model, reservePercent: settings.reservePercent)
        let radius = reachPlanner.gridRadiusM(pack: pack, cruiseKmh: planCruiseKmh)
        if let g = reachGrid, g.covers(origin), g.radiusM >= radius * 0.8 { recomputeReach(); loadRoadRays(); return }
        if reachTask != nil {
            // Already fetching for this spot: wait for it. For somewhere else (a new start point): start over.
            if let pending = reachTaskOrigin, Geo.distanceM(pending, origin) < 1500 { return }
            reachTask?.cancel(); reachTask = nil
        }
        // The old shape belongs to another spot; don't leave it on screen while the new one loads.
        if let g = reachGrid, !g.covers(origin) { reachGrid = nil; reach = nil }
        reachLoading = true
        reachTaskOrigin = origin
        roadTask?.cancel(); roadTask = nil
        roadProfiles = [:]; roadAttempted = []; roadAim = [:]; roadFailed = [:]; roadIssue = nil
        roadRaysDone = 0; roadTerrainMissing = false
        reachTask = Task { [weak self] in
            var grid = ReachGrid(origin: origin, radiusM: radius)
            async let wx = WeatherService.current(at: origin)
            let elevations = await ElevationService.elevations(grid.samplePoints, zoom: 10)
            grid.setElevations(elevations)
            let w = await wx
            guard let self, !Task.isCancelled else { return }
            if let w { self.weather = w }
            self.reachGrid = grid
            self.reachLoading = false
            self.reachTask = nil
            self.recomputeReach()
            self.loadRoadRays()
        }
    }

    /// Replace the straight-line estimate, direction by direction, with real routes from Apple Maps. A few
    /// at a time so Apple doesn't throttle us; the shape updates as each one lands. Done once per grid.
    private func loadRoadRays() {
        guard roadTask == nil, !isNavigating, let grid = reachGrid else { return }
        let todo = (0..<grid.rays).filter { !roadAttempted.contains($0) }
        guard !todo.isEmpty else { return }
        let origin = grid.origin, full = grid.radiusM
        // Aim each route a little past the reach it has to show (shorter routes come back faster), never past
        // what a full charge could need.
        let jobs: [(ray: Int, bearing: Double, aim: Double)] = todo.map { j in
            let need = reach.flatMap { j < $0.oneWayRadiusM.count ? $0.oneWayRadiusM[j] : nil } ?? full * 0.5
            let aim = min(full, max(3_000, need * 1.5, roadAim[j].map { $0 * 1.3 } ?? 0))
            return (j, grid.bearingDeg(ray: j), aim)
        }
        roadTask = Task { [weak self] in
            await withTaskGroup(of: (Int, Double, RoadReachService.Outcome).self) { group in
                // As many in flight as Apple will take; if it throttles, each request waits as long as Apple says.
                var next = 0
                while next < min(8, jobs.count) {
                    let job = jobs[next]; next += 1
                    group.addTask { (job.ray, job.aim, await RoadReachService.profile(origin: origin, bearingDeg: job.bearing, aimM: job.aim)) }
                }
                while let (ray, aim, outcome) = await group.next() {
                    guard !Task.isCancelled, let self, self.reachGrid?.origin == origin else { group.cancelAll(); return }
                    self.roadAttempted.insert(ray)
                    switch outcome {
                    case .done(let r):
                        self.roadProfiles[ray] = r.profile
                        self.roadAim[ray] = aim
                        self.roadFailed[ray] = nil
                        if r.profile.fromRoads, !r.profile.blocked { self.roadRaysAreBike = r.bike }
                        if !r.hasTerrain { self.roadTerrainMissing = true }
                    case .failed(let why):
                        // Keep any route we already had for this direction; ask again next time the map opens.
                        if self.roadProfiles[ray] == nil { self.roadAttempted.remove(ray) }
                        self.roadFailed[ray] = why
                    }
                    self.roadRaysDone = self.roadProfiles.count
                    self.updateRoadIssue()
                    self.recomputeReach(extending: false)
                    if next < jobs.count {
                        let job = jobs[next]; next += 1
                        group.addTask { (job.ray, job.aim, await RoadReachService.profile(origin: origin, bearingDeg: job.bearing, aimM: job.aim)) }
                    }
                }
            }
            guard let self else { return }
            self.roadTask = nil
            // More battery may have asked for longer routes while this pass ran.
            self.recomputeReach()
        }
    }

    private func updateRoadIssue() {
        guard !roadFailed.isEmpty else { roadIssue = nil; return }
        let counts = Dictionary(grouping: roadFailed.values, by: { $0 }).mapValues(\.count)
        let (why, n) = counts.max { $0.value < $1.value }!
        roadIssue = roadFailed.count == 1 ? "1 direction couldn't be routed: \(why)"
                                          : "\(roadFailed.count) directions couldn't be routed (\(n)×: \(why))"
    }

    /// Re-run the reach model on the terrain already fetched (battery slider, settings, wind).
    func recomputeReach() { recomputeReach(extending: true) }

    private func recomputeReach(extending: Bool) {
        // No shape yet: nothing to redo. The map screens start the range check themselves (it asks Apple for
        // dozens of routes, so a settings change elsewhere shouldn't).
        guard let grid = reachGrid else { return }
        guard let pack = planningPack else { reach = nil; return }
        let reachPlanner = ReachPlanner(model: planner.model, reservePercent: settings.reservePercent)
        let profiles = (0..<grid.rays).map {
            roadProfiles[$0] ?? ReachProfile.straightLine(grid: grid, ray: $0, roadFactor: reachPlanner.roadFactor)
        }
        reach = reachPlanner.reach(origin: grid.origin, profiles: profiles,
                                   hasTerrain: grid.elevationsM != nil && !roadTerrainMissing,
                                   pack: pack, cruiseKmh: planCruiseKmh, weather: weather ?? .calm)

        // More battery (the slider, a bigger scooter) can reach past the end of a route fetched for less: fetch
        // those directions again, aimed further out. The shape grows as they come back.
        guard extending, let r = reach else { return }
        var grow = false
        for (j, pr) in roadProfiles where pr.fromRoads && !pr.blocked && !pr.deadEnd && roadAttempted.contains(j) {
            let end = pr.crowM.last ?? 0
            let aim = roadAim[j] ?? grid.radiusM
            if j < r.oneWayRadiusM.count, r.oneWayRadiusM[j] > end * 0.9, aim < grid.radiusM * 0.98 {
                roadAttempted.remove(j); grow = true
            }
        }
        if grow { loadRoadRays() }
    }

    // MARK: Planning

    func requestLocation(for user: String = "map") {
        locationUsers.insert(user)
        if location.authorizationStatus == .notDetermined { location.requestWhenInUseAuthorization() }
        location.startUpdatingLocation()
    }

    /// Where routes start. In demo mode with no location permission, start downtown Chicago so the whole
    /// flow can still be tried on the simulator.
    /// Where planning starts: a start point the rider chose on the map (planning a ride from somewhere they'll
    /// take the scooter), else their location.
    var planOrigin: CLLocationCoordinate2D? {
        customStart.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) } ?? bestKnownOrigin
    }

    /// Navigation can only start from where the rider actually is. With a start point somewhere else, wait
    /// until they're within ~300 m of it (demo mode always can).
    var canStartNavigation: Bool {
        guard let s = customStart, !(vm?.isDemo ?? false) else { return true }
        guard let u = userCoordinate ?? location.location?.coordinate else { return false }
        return Geo.distanceM(GeoPoint(lat: u.latitude, lon: u.longitude), GeoPoint(lat: s.lat, lon: s.lon)) < 300
    }

    var bestKnownOrigin: CLLocationCoordinate2D? {
        userCoordinate ?? location.location?.coordinate
            ?? ((vm?.isDemo ?? false) ? CLLocationCoordinate2D(latitude: 41.8827, longitude: -87.6233) : nil)
    }

    /// Plan a fresh route to a place (no stops).
    func plan(to destination: MKMapItem) {
        planRoute(to: destination, via: [])
    }

    /// Add a stop to the previewed route where it makes the smallest detour, and plan again.
    func addStop(_ item: MKMapItem) {
        guard let dest = planDestination ?? route?.destination, stops.count < Self.maxStops, let o = planOrigin else { return }
        func g(_ m: MKMapItem) -> GeoPoint { GeoPoint(lat: m.placemark.coordinate.latitude, lon: m.placemark.coordinate.longitude) }
        let i = RouteLegs.bestInsertIndex(origin: GeoPoint(lat: o.latitude, lon: o.longitude),
                                          stops: stops.map(g), destination: g(dest), new: g(item))
        var next = stops
        next.insert(item, at: i)
        planRoute(to: dest, via: next)
    }

    /// Replan through these places in this order: every one but the last is a stop, the last is the
    /// destination. Used by drag-to-reorder (the destination can move too) and swipe-to-remove.
    func setWaypoints(_ points: [MKMapItem]) {
        guard let last = points.last, points.count - 1 <= Self.maxStops else { return }
        planRoute(to: last, via: Array(points.dropLast()))
    }

    /// Plan start → each stop in order → destination, one Apple Maps leg at a time, joined into one route.
    func planRoute(to destination: MKMapItem, via stops: [MKMapItem]) {
        guard let origin = planOrigin else {
            error = "Waiting for your location — make sure Location is allowed for NaveeApp."
            requestLocation(); return
        }
        let previous = (route, self.stops, planDestination)
        self.stops = stops
        planDestination = destination
        planGeneration += 1
        let generation = planGeneration
        if phase == .preview, route != nil { replanning = true } else { phase = .planning }
        error = nil
        let pref = settings.routePreference, flatter = settings.fewerHills
        Task {
            do {
                async let wx = WeatherService.current(at: GeoPoint(lat: origin.latitude, lon: origin.longitude))
                var legs: [[PlannedRoute]] = []
                var from = origin
                for target in stops + [destination] {
                    // No stops: Apple's alternatives so the energy check can pick. With stops: alternatives per
                    // leg only when "Fewer hills" needs a choice, else just Apple's first (fewer requests).
                    let wantAlternates = stops.isEmpty || flatter
                    let (routes, bike) = try await RouteService.directions(from: from, to: target,
                                                                           alternates: wantAlternates, preference: pref)
                    var options: [PlannedRoute] = []
                    for r in routes.prefix(stops.isEmpty ? 3 : 2) {
                        options.append(await RouteService.prepare(r, destination: target, bike: bike, preference: pref))
                    }
                    legs.append(options)
                    from = target.placemark.coordinate
                }
                self.weather = await wx
                guard generation == self.planGeneration, self.phase == .preview || self.phase == .planning else { return }
                let picked = legs.map { flatter ? flattest($0) : $0 }
                if stops.isEmpty {
                    self.route = choose(picked[0])
                } else {
                    self.route = RouteService.join(picked.map { $0[0] }, stops: stops)
                }
                self.phase = .preview
                self.replanning = false
                refreshPreview()
            } catch {
                guard generation == self.planGeneration, self.phase == .preview || self.phase == .planning else { return }
                self.replanning = false
                self.error = stops.isEmpty ? error.localizedDescription
                                           : "Couldn't route through every stop: \(error.localizedDescription)"
                // Adding, removing or reordering a stop failed: keep the route that was showing.
                if let r = previous.0 {
                    self.route = r; self.stops = previous.1; self.planDestination = previous.2
                    self.phase = .preview; refreshPreview()
                } else {
                    self.stops = []; self.planDestination = nil; self.phase = .idle
                }
            }
        }
    }

    /// "Fewer hills": put the alternative with the least climbing first, as long as it isn't more than a
    /// quarter longer than Apple's first choice.
    private func flattest(_ options: [PlannedRoute]) -> [PlannedRoute] {
        guard let first = options.first, options.count > 1 else { return options }
        let ok = options.filter { $0.path.lengthM <= first.path.lengthM * 1.25 }
        guard let best = ok.min(by: { $0.climbM < $1.climbM }), best.id != first.id,
              best.climbM < first.climbM - 5 else { return options }
        var b = best
        b.choseForHills = true
        return [b] + options.filter { $0.id != best.id }
    }

    /// Apple's first route, unless it won't comfortably make it and another one would (or uses less energy).
    private func choose(_ candidates: [PlannedRoute]) -> PlannedRoute? {
        // "Fewer hills" already chose: keep its pick.
        guard let first = candidates.first, let pack = planningPack, !first.choseForHills else { return candidates.first }
        let p = planner, w = weather ?? .calm
        let f = candidates.map { p.forecast(segments: $0.segments, pack: pack, cruiseKmh: planCruiseKmh, weather: w) }
        if f[0].verdict.severity <= 1 { return first }
        let best = f.indices.min { (f[$0].verdict.severity, -f[$0].arrivalPercent) < (f[$1].verdict.severity, -f[$1].arrivalPercent) }!
        var r = candidates[best]
        r.choseForEnergy = best != 0
        return r
    }

    func refreshPreview() {
        guard phase == .preview, let route, let pack = planningPack else { return }
        let p = planner, w = weather ?? .calm
        forecast = p.forecast(segments: route.segments, pack: pack, cruiseKmh: planCruiseKmh, weather: w)
        // Round trip: the way back starts with whatever's left on arrival.
        if let f = forecast {
            let back = PackState(percent: f.arrivalPercent, healthPercent: pack.healthPercent, temperatureC: pack.temperatureC)
            roundTripArrival = p.forecast(segments: RouteProfile.reversed(route.segments), pack: back,
                                          cruiseKmh: planCruiseKmh, weather: w).arrivalPercent
        }
    }

    func cancelPreview() {
        planGeneration += 1
        phase = .idle; route = nil; stops = []; planDestination = nil; replanning = false
        forecast = nil; roundTripArrival = nil
    }

    // MARK: Navigating

    func start() {
        guard let route else { return }
        let isDemo = vm?.isDemo ?? false
        tracker = GuidanceTracker(steps: route.steps, routeLengthM: route.path.lengthM, metric: metric)
        monitor = RangeAlertMonitor()
        progressM = 0; lastMatchAlong = 0; liveCruiseKmh = nil; banner = nil; guidance = nil
        startTime = Date()
        if let pack { meter = TripEnergyMeter(startPercent: pack.percent, fullUsableWh: planner.model.fullPackUsableWh(pack)) }
        phase = .navigating
        roadTask?.cancel(); roadTask = nil   // keep Apple's routing budget for rerouting
        whatIfPercent = nil   // the ride itself always runs on the real battery
        UIApplication.shared.isIdleTimerDisabled = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }

        if isDemo {
            vm?.setDemoRiding(true)
            riderCoordinate = route.path.points.first.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
        } else {
            if location.authorizationStatus == .authorizedWhenInUse || location.authorizationStatus == .authorizedAlways {
                location.allowsBackgroundLocationUpdates = true
                location.showsBackgroundLocationIndicator = true
            }
            location.pausesLocationUpdatesAutomatically = false
            useNavigationAccuracy()
            location.startUpdatingLocation()
        }
        // 1 Hz loop: integrate pack power, advance the demo rider, recompute the forecast.
        let t = Timer(timeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.onTick() } }
        RunLoop.main.add(t, forMode: .common)
        tick = t

        if let f = recomputeForecast(), let a = monitor.initial(f, nowS: 0) { present(a) }
        let departure = tracker?.departurePrompt()   // always called: it marks the first turn as announced
        if settings.voice, let s = departure { voice.say(s, interrupt: true) }
    }

    func end() {
        if let meter, let pct = pack?.percent {
            RangeSettings.setLearnedFactor(meter.updatedLearnedFactor(prior: learnedFactor, endPercent: pct), model: modelID)
        }
        tick?.invalidate(); tick = nil
        if vm?.isDemo ?? false { vm?.setDemoRiding(false) }
        location.allowsBackgroundLocationUpdates = false
        useBrowsingAccuracy()
        if locationRequests == 0 { location.stopUpdatingLocation() }
        UIApplication.shared.isIdleTimerDisabled = false
        voice.stop()
        tracker = nil; meter = nil; banner = nil; guidance = nil
        phase = .idle; route = nil; stops = []; forecast = nil; riderCoordinate = nil
    }

    func dismissBanner() { banner = nil }

    func resetLearning() { RangeSettings.setLearnedFactor(1.0, model: modelID); refreshPreview(); recomputeReach() }

    private func onTick() {
        guard phase == .navigating else { return }
        let nowMs = Int64(Date().timeIntervalSince(startTime) * 1000)
        if let w = vm?.readings.power, vm?.readings.batteryPercent != nil { meter?.addPower(watts: w, atMs: nowMs) }

        if vm?.isDemo ?? false, let route {
            // Simulated rider: move along the route at the demo scooter's speed.
            let kmh = vm?.readings.speedKmh ?? 0
            let along = min(route.path.lengthM, progressM + kmh / 3.6)
            if let p = route.path.point(atDistance: along) {
                handleFix(GeoPoint(lat: p.lat, lon: p.lon), accuracyM: 5, speedKmh: kmh)
            }
        }
        if let f = recomputeForecast(), let a = monitor.update(f, nowS: Double(nowMs) / 1000) { present(a) }
    }

    @discardableResult
    private func recomputeForecast() -> RangeForecast? {
        guard let route, let pack else { forecast = nil; return nil }
        let p = planner
        let k = meter?.blendedFactor(prior: p.model.learnedFactor, currentPercent: pack.percent) ?? p.model.learnedFactor
        let f = p.forecast(segments: route.segments, progressM: progressM, pack: pack, cruiseKmh: cruiseKmh,
                           weather: weather ?? .calm, factor: k)
        forecast = f
        return f
    }

    private func handleFix(_ p: GeoPoint, accuracyM: Double, speedKmh: Double) {
        guard phase == .navigating, let route, var tracker else { return }
        guard let match = route.path.match(p, hintM: lastMatchAlong) else { return }
        let u = tracker.update(match: match, accuracyM: accuracyM, speedKmh: speedKmh)
        self.tracker = tracker
        guidance = u

        // Energy bookkeeping: what the model says the stretch just ridden should have cost.
        if tracker.alongM > progressM {
            let modelled = planner.modelledWh(segments: route.segments, fromM: progressM, toM: tracker.alongM,
                                              speedKmh: max(8, speedKmh), weather: weather ?? .calm)
            meter?.addModelled(modelled)
        }
        progressM = tracker.alongM
        lastMatchAlong = match.offsetM < 40 ? match.alongM : lastMatchAlong
        if let c = route.path.point(atDistance: progressM) {
            riderCoordinate = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lon)
        }
        // Learn the rider's actual cruising speed (moving only), smoothed over ~a minute.
        if speedKmh > 6 { liveCruiseKmh = (liveCruiseKmh ?? speedKmh) * 0.98 + speedKmh * 0.02 }

        if let s = u.speak, settings.voice { voice.say(s, interrupt: true) }
        if u.arrived, phase == .navigating {
            phase = .arrived
            tick?.invalidate(); tick = nil
            if vm?.isDemo ?? false { vm?.setDemoRiding(false) }
        } else if u.offRoute {
            reroute(from: p)
        }
    }

    private func reroute(from p: GeoPoint) {
        guard Date().timeIntervalSince(lastReroute) > 15, let current = route else { return }
        lastReroute = Date()
        if settings.voice { voice.say("Rerouting.") }
        // Stops not reached yet still need visiting: route through them again.
        let remaining = zip(current.stops, current.stopAtM).filter { $0.1 > progressM + 30 }.map { $0.0 }
        let dest = current.destination, pref = current.preference
        Task {
            var legs: [PlannedRoute] = []
            var from = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
            for target in remaining + [dest] {
                guard let result = try? await RouteService.directions(from: from, to: target, alternates: false, preference: pref),
                      let first = result.routes.first else { return }
                legs.append(await RouteService.prepare(first, destination: target, bike: result.bike, preference: pref))
                from = target.placemark.coordinate
            }
            guard phase == .navigating, let fresh = RouteService.join(legs, stops: remaining) else { return }
            route = fresh
            stops = remaining
            tracker = GuidanceTracker(steps: fresh.steps, routeLengthM: fresh.path.lengthM, metric: metric)
            progressM = 0; lastMatchAlong = 0
            recomputeForecast()
        }
    }

    // MARK: Alerts

    private func present(_ a: RangeAlert) {
        let b = Self.banner(for: a, metric: metric)
        banner = b
        if settings.voice { voice.say(Self.spoken(a, metric: metric)) }
        UINotificationFeedbackGenerator().notificationOccurred(b.severity >= 2 ? .warning : .success)
        if UIApplication.shared.applicationState != .active {
            let content = UNMutableNotificationContent()
            content.title = b.title
            content.body = b.detail
            content.sound = .default
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "range", content: content, trigger: nil))
        }
    }

    nonisolated static func speedText(_ kmh: Double, metric: Bool) -> String {
        metric ? "\(Int(kmh.rounded(.down))) km/h" : "\(Int((kmh * Units.milesPerKm).rounded(.down))) mph"
    }

    nonisolated static func banner(for a: RangeAlert, metric: Bool) -> RangeBanner {
        switch a {
        case .tight(let pct):
            return RangeBanner(alert: a, title: "Arriving with about \(max(0, pct))%",
                               detail: "Little margin left. An easier pace or ECO mode will stretch it.")
        case .slowDown(let v, _):
            return RangeBanner(alert: a, title: "Slow down to reach your destination",
                               detail: "Not enough charge at your current pace. Stay under \(speedText(v, metric: metric)) to arrive with your reserve.")
        case .cannotReach(let short):
            let detail = short < 150
                ? "You'd arrive with almost nothing left, even riding slowly. Plan a charging stop."
                : "About \(NavDistance.short(short, metric: metric)) short, even riding slowly. Plan a charging stop."
            return RangeBanner(alert: a, title: "Not enough charge to get there", detail: detail)
        case .recovered(let pct):
            return RangeBanner(alert: a, title: "Back on track", detail: "Now arriving with about \(max(0, pct))%.")
        }
    }

    nonisolated static func spoken(_ a: RangeAlert, metric: Bool) -> String {
        switch a {
        case .tight(let pct): return "Heads up. You'll arrive with about \(max(0, pct)) percent."
        case .slowDown(let v, _):
            let unit = metric ? "kilometers per hour" : "miles per hour"
            let n = metric ? Int(v.rounded(.down)) : Int((v * Units.milesPerKm).rounded(.down))
            return "Range warning. Keep under \(n) \(unit) to reach your destination."
        case .cannotReach: return "Range warning. Not enough charge to reach your destination. Plan a charging stop."
        case .recovered(let pct): return "Range is back on track. Arriving with about \(max(0, pct)) percent."
        }
    }
}

extension NavigationSession: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        Task { @MainActor in
            // Only republish when we've actually moved — every fix would redraw any screen watching us.
            if let old = self.userCoordinate {
                let moved = CLLocation(latitude: old.latitude, longitude: old.longitude).distance(from: l)
                if moved > 15 { self.userCoordinate = l.coordinate }
            } else {
                self.userCoordinate = l.coordinate
            }
            guard self.phase == .navigating, !(self.vm?.isDemo ?? false),
                  l.horizontalAccuracy >= 0, l.horizontalAccuracy < 65, -l.timestamp.timeIntervalSinceNow < 5 else { return }
            // Prefer the scooter's speedometer; fall back to GPS speed.
            let kmh = self.vm?.readings.speedKmh ?? max(0, l.speed * 3.6)
            self.handleFix(GeoPoint(lat: l.coordinate.latitude, lon: l.coordinate.longitude),
                           accuracyM: l.horizontalAccuracy, speedKmh: kmh)
        }
    }

    /// iOS calls this at launch too, so only (re)start GPS for a screen that asked for it or a ride in progress;
    /// starting it here unconditionally left navigation-grade GPS on from launch.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let s = manager.authorizationStatus
        guard s == .authorizedWhenInUse || s == .authorizedAlways else { return }
        Task { @MainActor in
            if self.locationRequests > 0 || self.isNavigating { self.location.startUpdatingLocation() }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// Spoken prompts that duck music/podcasts only while talking. Audio-session (de)activation can block, so
/// it runs on a private queue, never the main thread.
///
/// Voice: iOS doesn't let third-party apps use Siri's voices, so by default we pick the highest-quality voice
/// installed for the device language (Premium > Enhanced > Compact). Premium voices are neural and sound close
/// to Siri; they're a free download in Settings → Accessibility → Read & Speak → Voices.
@MainActor
final class VoiceGuide: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    nonisolated private let audioQueue = DispatchQueue(label: "naveeapp.voice.audio")
    /// Empty = best available.
    var voiceIdentifier = ""

    override init() { super.init(); synth.delegate = self }

    /// `interrupt`: a fresh turn instruction cuts off whatever is still being said (at a word boundary), so
    /// prompts never queue up and play late.
    func say(_ text: String, interrupt: Bool = false) {
        if interrupt, synth.isSpeaking { synth.stopSpeaking(at: .word) }
        let spoken = SpokenText.expand(text)
        audioQueue.async {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
            try? session.setActive(true)
            Task { @MainActor in
                let u = AVSpeechUtterance(string: spoken)
                u.voice = self.selectedVoice
                u.rate = AVSpeechUtteranceDefaultSpeechRate   // neural voices sound most natural at their default pace
                u.pitchMultiplier = 1.0
                u.postUtteranceDelay = 0.1
                self.synth.speak(u)
            }
        }
    }

    func stop() { synth.stopSpeaking(at: .immediate) }

    var selectedVoice: AVSpeechSynthesisVoice? {
        if !voiceIdentifier.isEmpty, let v = AVSpeechSynthesisVoice(identifier: voiceIdentifier) { return v }
        return Self.bestVoice()
    }

    /// Voices usable for the device language, best first. Excludes novelty voices (Bells, Whisper…) and
    /// Personal Voice (needs its own permission).
    static func installedVoices() -> [AVSpeechSynthesisVoice] {
        let lang = AVSpeechSynthesisVoice.currentLanguageCode()
        let base = String(lang.prefix(2))
        let all = AVSpeechSynthesisVoice.speechVoices().filter { v in
            if #available(iOS 17.0, *) {
                if v.voiceTraits.contains(.isNoveltyVoice) || v.voiceTraits.contains(.isPersonalVoice) { return false }
            }
            return v.language.hasPrefix(base)
        }
        return all.sorted {
            if $0.quality.rawValue != $1.quality.rawValue { return $0.quality.rawValue > $1.quality.rawValue }
            if ($0.language == lang) != ($1.language == lang) { return $0.language == lang }
            return $0.name < $1.name
        }
    }

    static func bestVoice() -> AVSpeechSynthesisVoice? {
        installedVoices().first ?? AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
    }

    static func qualityLabel(_ v: AVSpeechSynthesisVoice) -> String {
        switch v.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        default: return "Compact"
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        guard !synthesizer.isSpeaking else { return }
        audioQueue.async {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
