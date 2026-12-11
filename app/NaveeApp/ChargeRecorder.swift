import Foundation
import Combine
import UserNotifications
import NaveeCore

/// Logs charging sessions from the scooter's readings (while Cruisr is connected, including in the background),
/// keeps them in `Documents/Charges`, and gives the time-to-full estimate, learning from past charges.
final class ChargeRecorder: ObservableObject {
    /// The charge happening now, if Cruisr has been watching it.
    @Published private(set) var current: ChargeSession?
    /// Saved charges from every scooter, newest first.
    @Published private(set) var sessions: [ChargeSession] = []

    /// A scooter whose charges are shown and learned from.
    struct ScooterKey: Equatable { let serial: String; let name: String }
    /// The scooter connected now, or the last one connected; nil shows every scooter's charges (demo mode, or no
    /// scooter known yet).
    @Published private(set) var scooter: ScooterKey?
    /// Saved charges from the current scooter, newest first.
    var scooterSessions: [ChargeSession] {
        guard let k = scooter else { return sessions }
        return sessions.filter { $0.isFrom(serial: k.serial, name: k.name) }
    }
    /// Keep a locked scooter on for the whole charge (Volt's KeepOnCharging): raise its "stay on while locked"
    /// time to 24 h for the charge, then put the rider's own value back. Off by default.
    @Published var keepOnWhileCharging: Bool = UserDefaults.standard.bool(forKey: "charging.keepOn") {
        didSet { UserDefaults.standard.set(keepOnWhileCharging, forKey: "charging.keepOn") }
    }

    private(set) var model = ChargeRateModel(history: [])
    private var tracker = ChargeTracker()
    private var connected = false
    private var lastAutosave = Date.distantPast
    /// Battery alerts: a notice when a charge reaches this level, and when the battery drops to this level.
    /// nil = off. They fire while Cruisr is connected, including in the background.
    @Published var chargeAlertLevel: Int? = UserDefaults.standard.object(forKey: "alerts.charge") as? Int {
        didSet { saveAlerts() }
    }
    @Published var lowAlertLevel: Int? = UserDefaults.standard.object(forKey: "alerts.low") as? Int {
        didSet { saveAlerts() }
    }
    private lazy var alerts = BatteryAlertTracker(chargeLevel: chargeAlertLevel, lowLevel: lowAlertLevel)
    private var keepOnNextTry = Date.distantPast
    private var keepOnTries = 0
    private var cancellables: Set<AnyCancellable> = []
    private weak var vm: ScooterViewModel?
    private let dir: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    /// One instance for the app: it attaches at launch so a background relaunch records too.
    static let shared = ChargeRecorder()

    init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        dir = docs.appendingPathComponent("Charges", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        loadAll()
        recoverInterrupted()
    }

    func attach(_ vm: ScooterViewModel) {
        guard self.vm == nil else { return }
        self.vm = vm
        follow(vm.readings)
        vm.$readings.receive(on: RunLoop.main).sink { [weak self] r in self?.update(r) }.store(in: &cancellables)
        vm.$connectionState.receive(on: RunLoop.main).sink { [weak self, weak vm] s in
            guard let self, let vm else { return }
            let now = (s == .ready) && !vm.isDemo
            if self.connected, !now, self.tracker.reset() == .ended { self.finish() }
            self.connected = now
        }.store(in: &cancellables)
    }

    // MARK: Estimate

    /// Minutes until the scooter reaches its charge limit (or 100 %), or nil when not charging.
    func minutesToFull(_ r: Readings) -> Double? {
        guard ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw),
              let pct = r.batteryPercent else { return nil }
        let limit = r.chargeLimitPercent ?? 0
        return model.minutesToTarget(pct: pct, target: limit > 0 ? limit : 100, amps: r.current,
                                     ratedAh: r.ratedCapacityAh ?? 13.5)
    }

    // MARK: Recording

    /// Keep `scooter` on the connected scooter. When the serial isn't known (disconnected, or not read yet), stay on
    /// the last one, or the last used one at launch.
    private func follow(_ r: Readings) {
        guard let vm else { return }
        var key = scooter
        if vm.isDemo {
            key = nil
        } else if let raw = r.serial, case let serial = Session.normalizedSerial(raw), !serial.isEmpty {
            key = ScooterKey(serial: serial, name: vm.displayName)
        } else if key == nil, let last = vm.lastUsedScooter {
            key = ScooterKey(serial: last.serial, name: last.name)
        }
        guard key != scooter else { return }
        scooter = key
        relearn()
    }

    private func update(_ r: Readings) {
        follow(r)
        guard connected, let vm else { return }
        let s = ChargeSample(t: Date().timeIntervalSince1970, pct: r.batteryPercent, voltage: r.voltage,
                             current: r.current, tempC: r.temperature)
        let charging = ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw)
        defer { keepOn(r, charging: charging) }
        if let pct = r.batteryPercent, let alert = alerts.update(percent: pct, charging: charging, at: s.t) {
            postAlert(alert, scooter: vm.displayName)
        }
        switch tracker.update(s, charging: charging) {
        case .started:
            keepOnTries = 0
            var c = ChargeSession(id: ChargeRecorder.newID(), scooterName: vm.displayName, scooterSerial: r.serial.map(Session.normalizedSerial),
                                  modelID: vm.advertisedID, startedAt: s.t, samples: [s])
            note(r, into: &c)
            current = c
            autosave(force: true)
        case .sampled:
            current?.samples.append(s)
            if var c = current { note(r, into: &c); current = c }
            autosave()
        case .ended:
            finish()
        case .none:
            break
        }
    }

    private func note(_ r: Readings, into c: inout ChargeSession) {
        c.limitPct = r.chargeLimitPercent ?? c.limitPct
        c.reportedHealthPct = r.batteryHealthPercent ?? c.reportedHealthPct
        c.cycles = r.chargeCycles ?? c.cycles
        c.ratedAh = r.ratedCapacityAh ?? c.ratedAh
    }

    private func finish() {
        guard var c = current else { return }
        current = nil
        try? FileManager.default.removeItem(at: currentURL)
        c.endedAt = c.samples.last?.t
        let a = ChargeAnalysis(c)
        // Keep real charges, not a few seconds of trickle.
        guard a.pctAdded >= 1 || a.durationS >= 300 else { return }
        save(c)
    }

    // MARK: Battery alerts

    private func saveAlerts() {
        let d = UserDefaults.standard
        if let c = chargeAlertLevel { d.set(c, forKey: "alerts.charge") } else { d.removeObject(forKey: "alerts.charge") }
        if let l = lowAlertLevel { d.set(l, forKey: "alerts.low") } else { d.removeObject(forKey: "alerts.low") }
        alerts.chargeLevel = chargeAlertLevel
        alerts.lowLevel = lowAlertLevel
        if chargeAlertLevel != nil || lowAlertLevel != nil {
            UNUserNotificationCenter.current().getNotificationSettings { s in
                guard s.authorizationStatus == .notDetermined else { return }
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
            }
        }
    }

    private func postAlert(_ alert: BatteryAlertTracker.Alert, scooter: String) {
        let c = UNMutableNotificationContent()
        switch alert {
        case .charged(let level):
            c.title = level >= 100 ? String(localized: "\(scooter) is charged") : String(localized: "\(scooter) is at \(level)%")
            c.body = level >= 100 ? String(localized: "You can unplug it.") : String(localized: "Unplug it now to stop at \(level)%.")
        case .low(let level):
            c.title = String(localized: "\(scooter) battery low")
            c.body = String(localized: "Down to \(level)%. Time to head home or find a charger.")
        }
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "battery.\(UUID().uuidString)", content: c, trigger: nil))
    }

    // MARK: Keep on while charging

    /// Whether this scooter has the "stay on while locked" control, so the switch is worth showing.
    var canKeepOn: Bool {
        guard let vm, let s = SettingsCatalog.setting("lock_expiry") else { return false }
        return s.supports(modelID: vm.advertisedID)
    }

    private func restoreKey(_ serial: String) -> String { "charging.keepOn.restore.\(serial)" }

    /// Raise a locked, charging scooter's lock duration to 24 h once per charge, and put the rider's value back
    /// when the charge is over (now, or at the next connection if the link dropped first). A value the rider set
    /// in the meantime is left alone.
    private func keepOn(_ r: Readings, charging: Bool) {
        guard let vm, let setting = SettingsCatalog.setting("lock_expiry"), setting.supports(modelID: vm.advertisedID),
              let serial = r.serial, let held = r.lockExpiryRaw, Date().timeIntervalSince(keepOnNextTry) >= 0 else { return }
        let key = restoreKey(serial)
        let saved = UserDefaults.standard.object(forKey: key) as? Int
        let raised = 3   // 24 h

        if charging, tracker.active {
            guard keepOnWhileCharging, r.locked == true, held < raised, keepOnTries < 3 else { return }
            if saved == nil { UserDefaults.standard.set(held, forKey: key) }
            keepOnTries += 1
            keepOnNextTry = Date().addingTimeInterval(60)
            vm.apply(setting, value: raised)
        } else if !charging, !tracker.active, let saved {
            if held == raised, saved != raised {
                keepOnNextTry = Date().addingTimeInterval(60)
                vm.apply(setting, value: saved)
            } else {
                UserDefaults.standard.removeObject(forKey: key)   // put back, or changed by the rider
            }
        }
    }

    // MARK: Storage

    private var currentURL: URL { dir.appendingPathComponent("current.json") }
    private func url(_ id: String) -> URL { dir.appendingPathComponent("\(id).json") }

    private func loadAll() {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        sessions = files
            .filter { $0.pathExtension == "json" && $0.lastPathComponent != "current.json" }
            .compactMap { (try? Data(contentsOf: $0)).flatMap { try? decoder.decode(ChargeSession.self, from: $0) } }
            .sorted { $0.startedAt > $1.startedAt }
        relearn()
    }

    /// The time-to-full estimate learns from the current scooter's recent charges only: packs and chargers differ.
    private func relearn() {
        model = ChargeRateModel(history: scooterSessions.prefix(12).map(ChargeAnalysis.init))
    }

    private func save(_ c: ChargeSession, fromCloud: Bool = false) {
        if let data = try? encoder.encode(c) { try? data.write(to: url(c.id), options: .atomic) }
        sessions.removeAll { $0.id == c.id }
        sessions.insert(c, at: 0)
        sessions.sort { $0.startedAt > $1.startedAt }
        relearn()
        if !fromCloud { CloudSync.shared.saved(.charge(c.id)) }
    }

    /// A charge logged on another device, from iCloud.
    func applyFromCloud(_ c: ChargeSession) { save(c, fromCloud: true) }

    func delete(_ id: String, fromCloud: Bool = false) {
        try? FileManager.default.removeItem(at: url(id))
        sessions.removeAll { $0.id == id }
        relearn()
        if !fromCloud { CloudSync.shared.deleted(.charge(id)) }
    }

    private func autosave(force: Bool = false) {
        guard let c = current, force || Date().timeIntervalSince(lastAutosave) > 120 else { return }
        lastAutosave = Date()
        if let data = try? encoder.encode(c) { try? data.write(to: currentURL, options: .atomic) }
    }

    /// A charge that was being logged when the app was killed is saved as it stood.
    private func recoverInterrupted() {
        guard let data = try? Data(contentsOf: currentURL),
              var c = try? decoder.decode(ChargeSession.self, from: data) else { return }
        try? FileManager.default.removeItem(at: currentURL)
        c.endedAt = c.samples.last?.t
        if ChargeAnalysis(c).pctAdded >= 1 { save(c) }
    }

    private static func newID() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "charge-\(f.string(from: Date()))"
    }

    /// Demo mode: add simulated charges so the screens have something to show.
    func addSampleCharges() {
        let day = 86_400.0
        let now = Date().timeIntervalSince1970
        for (i, from) in [28, 41, 17].enumerated() {
            var s = SampleCharge.make(startedAt: now - Double(i + 1) * 2.3 * day, fromPct: from)
            s.reportedHealthPct = 97 + i
            s.cycles = 41 - i * 2
            save(s)
        }
    }
}

extension ChargeAnalysis {
    /// Round to whole minutes and format, e.g. "1h 20m".
    static func formatMinutes(_ m: Double) -> String { Estimates.humanDuration(minutes: max(1, Int(m.rounded()))) }
}
