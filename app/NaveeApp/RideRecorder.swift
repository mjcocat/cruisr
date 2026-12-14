import Foundation
import Combine
import CoreLocation
import UIKit
import UserNotifications
import NaveeCore

/// A saved ride's headline numbers and a small route outline, so the rides list never has to load every
/// track. Kept in `Rides/index.json` next to the ride files.
struct RideSummary: Codable, Identifiable, Equatable {
    var id: String
    var title: String
    var startedAt: Date
    var scooterName: String
    var scooterSerial: String?
    var distanceKm: Double
    var movingS: Double
    var elapsedS: Double
    var avgKmh: Double
    var maxKmh: Double
    var energyWh: Double?
    var batteryUsedPct: Int?
    var place: String?
    /// Up to ~80 points of the route, with each point's speed colour (0…1), for the list's route outline.
    var outline: [GeoPoint]
    var outlineColors: [Double]
    /// What Cruisr Intelligence uses (speed and drive-mode bins, climb, energy). nil in an index written before
    /// Intelligence, which is then rebuilt from the ride files once.
    var stats: RideStats?

    init(_ a: RideAnalysis) {
        let t = a.track
        let start = Date(timeIntervalSince1970: t.startedAt)
        id = t.id
        title = t.title(hourOfDay: Calendar.current.component(.hour, from: start))
        startedAt = start
        scooterName = t.scooterName
        scooterSerial = t.scooterSerial
        distanceKm = a.distanceKm
        movingS = a.movingS
        elapsedS = a.elapsedS
        avgKmh = a.avgMovingKmh
        maxKmh = a.maxKmh
        energyWh = a.energyWh.map { $0 - (a.regenWh ?? 0) }
        batteryUsedPct = a.batteryUsedPct
        place = RideSummary.placeText(t)
        let step = max(1, a.points.count / 80)
        outline = Swift.stride(from: 0, to: a.points.count, by: step).map { a.points[$0] }
        let colors = a.colorFractions
        outlineColors = Swift.stride(from: 0, to: colors.count, by: step).map { colors[$0] }
        stats = RideStats(a)
    }

    static func placeText(_ t: RideTrack) -> String? {
        switch (t.startPlace, t.endPlace) {
        case let (a?, b?) where a != b: return "\(a) → \(b)"
        case let (a?, _): return a
        case let (nil, b?): return b
        default: return nil
        }
    }
}

/// Rides on disk: `Documents/Rides/<id>.json` per ride, `index.json` for the list, and `current.json` for
/// the ride being recorded (so a crash or a killed app loses at most half a minute).
final class RideStore: ObservableObject {
    @Published private(set) var summaries: [RideSummary] = []

    private let dir: URL
    private let encoder: JSONEncoder = { let e = JSONEncoder(); return e }()
    private let decoder = JSONDecoder()

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Rides", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        loadIndex()
    }

    private var indexURL: URL { dir.appendingPathComponent("index.json") }
    var currentURL: URL { dir.appendingPathComponent("current.json") }
    private func url(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }

    private func loadIndex() {
        if let data = try? Data(contentsOf: indexURL), let list = try? decoder.decode([RideSummary].self, from: data),
           list.allSatisfy({ $0.stats?.version == RideStats.currentVersion }) {
            summaries = list.sorted { $0.startedAt > $1.startedAt }
        } else {
            rebuildIndex()
        }
    }

    /// Rebuild the list from the ride files (first launch of this version, or a damaged index).
    func rebuildIndex() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        summaries = files
            .filter { $0.pathExtension == "json" && !["index", "current"].contains($0.deletingPathExtension().lastPathComponent) }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? decoder.decode(RideTrack.self, from: $0) } }
            .map { RideSummary(RideAnalysis($0)) }
            .sorted { $0.startedAt > $1.startedAt }
        saveIndex()
    }

    private func saveIndex() {
        if let data = try? encoder.encode(summaries) { try? data.write(to: indexURL, options: .atomic) }
    }

    func load(_ id: String) -> RideTrack? {
        (try? Data(contentsOf: url(id))).flatMap { try? decoder.decode(RideTrack.self, from: $0) }
    }

    /// `fromCloud`: it arrived from iCloud, so it isn't sent back.
    func save(_ track: RideTrack, fromCloud: Bool = false) {
        guard let data = try? encoder.encode(track) else { return }
        try? data.write(to: url(track.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        let summary = RideSummary(RideAnalysis(track))
        summaries.removeAll { $0.id == track.id }
        summaries.append(summary)
        summaries.sort { $0.startedAt > $1.startedAt }
        saveIndex()
        if !fromCloud { CloudSync.shared.saved(.ride(track.id)) }
    }

    func delete(_ id: String, fromCloud: Bool = false) {
        try? FileManager.default.removeItem(at: url(id))
        summaries.removeAll { $0.id == id }
        saveIndex()
        if !fromCloud { CloudSync.shared.deleted(.ride(id)) }
    }

    func rename(_ id: String, to name: String) {
        guard var t = load(id) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        t.name = trimmed.isEmpty ? nil : trimmed
        save(t)
    }

    // In-progress ride.
    /// The ride in progress, saved every 30 s in case the app is killed. A long ride is a few MB of JSON, so it's
    /// encoded and written off the main thread, in order (a serial queue), never blocking the ride screen.
    private static let currentQueue = DispatchQueue(label: "cruisr.rides.current", qos: .utility)
    func saveCurrent(_ track: RideTrack) {
        let url = currentURL
        Self.currentQueue.async {
            if let data = try? JSONEncoder().encode(track) { try? data.write(to: url, options: .atomic) }
        }
    }
    func loadCurrent() -> RideTrack? {
        (try? Data(contentsOf: currentURL)).flatMap { try? decoder.decode(RideTrack.self, from: $0) }
    }
    func clearCurrent() {
        let url = currentURL
        // After any pending save, so a late write can't bring a finished ride back as "interrupted".
        Self.currentQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    /// A GPX copy of a ride in the temporary folder, for the share sheet.
    func gpxFile(_ id: String) -> URL? {
        guard let t = load(id) else { return nil }
        let a = RideAnalysis(t)
        let title = t.title(hourOfDay: Calendar.current.component(.hour, from: Date(timeIntervalSince1970: t.startedAt)))
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HHmm"
        let name = "\(title) \(f.string(from: Date(timeIntervalSince1970: t.startedAt))).gpx"
            .replacingOccurrences(of: "/", with: "-")
        let out = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try a.gpx(title: title).write(to: out, atomically: true, encoding: .utf8); return out } catch { return nil }
    }
}

/// Records rides: GPS fixes (kept running in the background while recording) merged with the scooter's
/// latest readings, with pause/resume, optional auto start/stop, and a crash-safe autosave.
final class RideRecorder: NSObject, ObservableObject, CLLocationManagerDelegate {
    /// The one instance, for the screens and for Siri / Shortcuts.
    static let shared = RideRecorder()

    enum State: Equatable { case idle, recording, paused }

    @Published private(set) var state: State = .idle
    /// Live figures for the Ride screen while recording.
    @Published private(set) var distanceKm = 0.0
    @Published private(set) var movingS = 0.0
    @Published private(set) var maxKmh = 0.0
    @Published private(set) var startedAt: Date?
    /// The ride just finished, for the Ride screen to open.
    @Published var finishedRideID: String?
    /// The scooter was locked while a ride you started by hand was recording: ask whether to end it.
    @Published var lockPrompt = false
    /// Start a ride when the scooter starts moving, finish after five minutes stopped.
    @Published var autoRecord: Bool = UserDefaults.standard.object(forKey: "rides.autoRecord") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoRecord, forKey: "rides.autoRecord") }
    }

    let store: RideStore
    private let manager = CLLocationManager()
    private var track: RideTrack?
    private var filter = RideSampleFilter()
    private var auto = AutoRideDetector()
    private var segment = 0
    /// Only a ride that started by itself also finishes by itself; a ride you started runs until you stop it.
    private var autoStarted = false
    private var pausedAt: Date?
    private var lastAutosave = Date.distantPast
    private var readings = Readings()
    private var scooterName = "Scooter"
    private var modelID = 0
    private var connected = false
    private var lastGPSKmh: Double?
    /// Last lock state seen while connected, to catch the moment it's locked.
    private var wasLocked: Bool?
    /// When the lock prompt went up; an unanswered prompt ends the ride after `lockedEndAfterS`.
    private var lockedSince: Date?
    private let lockedEndAfterS: TimeInterval = 10 * 60
    /// Whether the scooter was charging when this ride started (only a charge that begins mid-ride ends it).
    private var chargingAtStart = false
    private var cancellables: Set<AnyCancellable> = []
    private weak var vm: ScooterViewModel?

    init(store: RideStore = RideStore()) {
        self.store = store
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        recoverInterruptedRide()
    }

    var isRecording: Bool { state != .idle }
    var elapsedS: Double {
        guard let s = startedAt else { return 0 }
        let paused = (track?.pausedSeconds ?? 0) + (pausedAt.map { Date().timeIntervalSince($0) } ?? 0)
        return max(0, Date().timeIntervalSince(s) - paused)
    }
    var avgKmh: Double { movingS > 0 ? distanceKm / (movingS / 3600) : 0 }

    /// Follow the scooter: its readings ride along with each fix, and its speed drives auto start/stop.
    func attach(_ vm: ScooterViewModel) {
        guard self.vm == nil else { return }
        self.vm = vm
        vm.$readings.receive(on: RunLoop.main).sink { [weak self] r in self?.scooterUpdated(r) }.store(in: &cancellables)
        vm.$connectionState.receive(on: RunLoop.main).sink { [weak self, weak vm] s in
            guard let self, let vm else { return }
            self.connected = (s == .ready) && !vm.isDemo
            if self.connected { self.scooterName = vm.modelName; self.modelID = vm.advertisedID }
            else { self.wasLocked = nil }
        }.store(in: &cancellables)
    }

    // MARK: Controls

    func start() {
        begin(auto: false)
        // For the "scooter locked, end ride?" notice when Cruisr is in the background. Asked once.
        UNUserNotificationCenter.current().getNotificationSettings { s in
            guard s.authorizationStatus == .notDetermined else { return }
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
    }

    /// Answer to the lock prompt: carry on recording (the scooter was only locked for a stop).
    func keepRecordingAfterLock() {
        lockPrompt = false
        lockedSince = nil
        clearLockNotice()
    }

    private func begin(auto byItself: Bool) {
        guard state == .idle else { return }
        autoStarted = byItself
        if let vm, connected {
            scooterName = vm.displayName
            modelID = vm.advertisedID
        }
        let now = Date()
        var t = RideTrack(id: RideRecorder.newID(now), scooterName: scooterName, modelID: modelID,
                          startedAt: now.timeIntervalSince1970)
        t.odometerStartKm = readings.odometerKm
        t.scooterSerial = connected ? readings.serial.map(Session.normalizedSerial) : nil
        track = t
        segment = 0
        distanceKm = 0; movingS = 0; maxKmh = 0
        startedAt = now
        pausedAt = nil
        chargingAtStart = connected && (readings.chargingStateRaw ?? 0) != 0
        state = .recording
        auto.setRecording(true)
        startLocation()
    }

    func pause() {
        guard state == .recording else { return }
        state = .paused
        pausedAt = Date()
        autosave(force: true)
    }

    func resume() {
        guard state == .paused else { return }
        if let p = pausedAt { track?.pausedSeconds += Date().timeIntervalSince(p) }
        pausedAt = nil
        segment += 1
        state = .recording
    }

    /// Finish and save. Returns the saved ride's id (nil if it was too short to keep).
    @discardableResult
    func finish(minimumKm: Double = 0.05) -> String? {
        guard state != .idle, var t = track else { return nil }
        if let p = pausedAt { t.pausedSeconds += Date().timeIntervalSince(p) }
        t.endedAt = Date().timeIntervalSince1970
        t.odometerEndKm = readings.odometerKm
        reset()
        guard t.samples.count >= 2, RideAnalysis(t).distanceKm >= minimumKm else { store.clearCurrent(); return nil }
        store.save(t)
        store.clearCurrent()
        finishedRideID = t.id
        nameEnds(of: t)
        return t.id
    }

    /// Throw the current ride away.
    func discard() {
        reset()
        store.clearCurrent()
    }

    private func reset() {
        track = nil
        state = .idle
        startedAt = nil
        pausedAt = nil
        lockPrompt = false
        lockedSince = nil
        chargingAtStart = false
        clearLockNotice()
        auto.setRecording(false)
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    // MARK: Inputs

    private func startLocation() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        // Automatic recording can begin while Cruisr is in the background (the scooter wakes it over Bluetooth),
        // and iOS only starts GPS from the background with "Always" permission. Ask once; iOS shows it once.
        case .authorizedWhenInUse where autoRecord: manager.requestAlwaysAuthorization()
        default: break
        }
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.startUpdatingLocation()
    }

    private func scooterUpdated(_ r: Readings) {
        readings = r
        guard connected else { return }
        if endedByScooter(r) { return }
        guard autoRecord else { return }
        let kmh = max(r.speedKmh ?? 0, lastGPSKmh ?? 0)
        switch auto.update(speedKmh: kmh, at: Date().timeIntervalSince1970) {
        case .start where state == .idle: begin(auto: true)
        case .stop where state == .recording && autoStarted: finish(minimumKm: 0.2)
        default: break
        }
    }

    // MARK: Lock and charging

    /// Ends (or offers to end) the ride when the scooter is locked or plugged in. True if the ride was ended.
    private func endedByScooter(_ r: Readings) -> Bool {
        defer { if let l = r.locked { wasLocked = l } }
        guard state != .idle else { return false }

        // Plugged in mid-ride: the ride is over (Volt's rule), so the charge can be logged on its own. Only the
        // battery's own charging flag counts here, never current flowing in, which regen braking also shows.
        let charging = (r.chargingStateRaw ?? 0) != 0
        if !charging { chargingAtStart = false }
        if charging, !chargingAtStart, (r.speedKmh ?? 0) < 1 {
            finish(minimumKm: autoStarted ? 0.2 : 0.05)
            return true
        }

        // Locked: a ride that started by itself ends at once; one you started asks first.
        if r.locked == true, wasLocked == false {
            if autoStarted { finish(minimumKm: 0.2); return true }
            lockPrompt = true
            lockedSince = Date()
            postLockNotice()
        } else if r.locked == false, lockPrompt {
            keepRecordingAfterLock()   // unlocked again before answering: still riding
        }
        return endIfLockUnanswered()
    }

    /// An unanswered lock prompt ends the ride after ten minutes.
    @discardableResult
    private func endIfLockUnanswered() -> Bool {
        guard lockPrompt, let since = lockedSince, Date().timeIntervalSince(since) >= lockedEndAfterS else { return false }
        finish()
        return true
    }

    private static let lockNoticeID = "ride.locked"

    private func postLockNotice() {
        guard UIApplication.shared.applicationState != .active else { return }
        let c = UNMutableNotificationContent()
        c.title = "Scooter locked"
        c.body = "Your ride is still recording. Open Cruisr to end it, or it ends by itself in 10 minutes."
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: Self.lockNoticeID, content: c, trigger: nil))
    }

    private func clearLockNotice() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [Self.lockNoticeID])
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        for loc in locs { add(loc) }
        guard state != .idle else { return }
        // Scooter readings stop when it switches off or the link drops; GPS keeps the auto-finish and the
        // unanswered lock prompt going.
        if endIfLockUnanswered() { return }
        if !connected, autoStarted, autoRecord,
           auto.update(speedKmh: lastGPSKmh ?? 0, at: Date().timeIntervalSince1970) == .stop, state == .recording {
            finish(minimumKm: 0.2)
        }
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if state == .recording { m.startUpdatingLocation() }
    }

    private func add(_ loc: CLLocation) {
        let gps: Double? = (loc.speed >= 0 && loc.speedAccuracy >= 0 && loc.speedAccuracy < 3) ? loc.speed * 3.6 : nil
        lastGPSKmh = gps
        guard state == .recording, var t = track else { return }
        let s = RideSample(t: loc.timestamp.timeIntervalSince1970, lat: loc.coordinate.latitude,
                           lon: loc.coordinate.longitude,
                           altM: loc.verticalAccuracy > 0 && loc.verticalAccuracy < 30 ? loc.altitude : nil,
                           accM: loc.horizontalAccuracy, gpsKmh: gps, scooterKmh: connected ? readings.speedKmh : nil,
                           batteryPct: connected ? readings.batteryPercent : nil,
                           voltage: connected ? readings.voltage : nil, current: connected ? readings.current : nil,
                           tempC: connected ? readings.temperature : nil, seg: segment,
                           mode: connected ? readings.drivingModeRaw : nil)
        guard filter.keep(s, after: t.samples.last) else { return }
        if let last = t.samples.last, last.seg == s.seg {
            let d = Geo.distanceM(last.point, s.point) / 1000
            let dt = s.t - last.t
            let v = gps ?? (dt > 0 ? d / (dt / 3600) : 0)
            distanceKm += d
            if v >= RideAnalysis.movingKmh, dt <= 30 { movingS += dt }
            if let g = gps, g > maxKmh, g < 80 { maxKmh = g }
        }
        t.samples.append(s)
        track = t
        autosave()
    }

    private func autosave(force: Bool = false) {
        guard let t = track, force || Date().timeIntervalSince(lastAutosave) > 30 else { return }
        lastAutosave = Date()
        store.saveCurrent(t)
    }

    /// A ride that was still recording when the app was killed is saved as it stood.
    private func recoverInterruptedRide() {
        guard var t = store.loadCurrent() else { return }
        t.endedAt = t.samples.last?.t ?? t.startedAt
        if t.samples.count >= 2, RideAnalysis(t).distanceKm >= 0.05 { store.save(t); nameEnds(of: t) }
        store.clearCurrent()
    }

    /// Fill in start/end place names (neighbourhood or town) once the ride is saved.
    private func nameEnds(of t: RideTrack) {
        guard let first = t.samples.first, let last = t.samples.last else { return }
        Task { [store] in
            let start = await RideRecorder.placeName(first.lat, first.lon)
            let end = await RideRecorder.placeName(last.lat, last.lon)
            guard start != nil || end != nil else { return }
            await MainActor.run {
                guard var saved = store.load(t.id) else { return }
                saved.startPlace = start; saved.endPlace = end
                store.save(saved)
            }
        }
    }

    private static func placeName(_ lat: Double, _ lon: Double) async -> String? {
        let marks = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon))
        guard let p = marks?.first else { return nil }
        return p.subLocality ?? p.locality ?? p.name
    }

    private static func newID(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "ride-\(f.string(from: d))"
    }

    // MARK: Demo

    /// Demo mode: save a simulated ride so the ride screens have something to show.
    func addSampleRide() {
        let start = Date().addingTimeInterval(-3 * 3600).timeIntervalSince1970
        var t = SampleRide.make(startedAt: start, scooterName: "UT5 MAX (demo)")
        t.id = "sample-\(Int(start))"
        store.save(t)
    }
}
