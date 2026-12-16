import Foundation
import Combine
import UIKit
import NaveeCore
import NaveeBLE

/// Bridges NaveeBLE + NaveeCore into SwiftUI. Real logic lives in NaveeCore (tested on CI); this republishes
/// events on the main thread. Supports a real Bluetooth connection and an on-device demo (FakeScooter).
final class ScooterViewModel: ObservableObject {
    enum Mode { case idle, real, demo }
    /// The one instance, so Siri and Shortcuts (which can launch the app in the background) reach the same
    /// connection as the screens.
    static let shared = ScooterViewModel()

    /// The owner key (Keychain; moved out of UserDefaults on first launch of this version).
    @Published var ownerKeyHex: String = OwnerKeyStore.load()
    @Published var discoveries: [ScooterBLE.Discovery] = []
    /// Scooters this phone has connected to. The key only goes to these, or to one the person confirms.
    @Published private(set) var savedScooters: [SavedScooter] = SavedScooterStore.load()
    /// A scooter that isn't saved, waiting for the person to confirm it may be offered the key.
    @Published var confirmTarget: ScooterBLE.Discovery?
    /// The last change's result, or why it was held back ("Stop the scooter first").
    @Published var changeMessage: String?
    /// Show the controls the official app hides on this model (Volt's experiments).
    @Published var showExperimental: Bool = UserDefaults.standard.bool(forKey: "controls.experimental") {
        didSet { UserDefaults.standard.set(showExperimental, forKey: "controls.experimental") }
    }
    @Published var connectionState: SessionState = .idle
    @Published var readings = Readings()
    @Published var advertisedID: Int = 0
    @Published var status: String = "Not connected"
    @Published var bluetoothOff = false
    @Published private(set) var mode: Mode = .idle
    /// The app's display units. Follows the connected scooter's own "Display units" setting, so the app and the
    /// dash always agree; remembered for when no scooter is connected (default: miles). The demo doesn't move
    /// it unless you change Display units there.
    @Published var useMetric: Bool = UserDefaults.standard.object(forKey: "units.metric") as? Bool ?? false {
        didSet { UserDefaults.standard.set(useMetric, forKey: "units.metric") }
    }

    @Published private(set) var isScanning = false
    /// The latest change result, for the guided model check (it waits for each change it makes).
    struct ChangeResult: Equatable { let id = UUID(); let key: String; let outcome: String }
    @Published private(set) var lastChangeResult: ChangeResult?
    /// Recording Bluetooth traffic for the guided model check, or nil. Fed on the main queue.
    private(set) var frameCapture: ModelCheck.FrameCapture?
    /// The setting whose change is in flight or just finished, so its row can show the result.
    @Published private(set) var lastChangeKey: String?
    /// Values the scooter acknowledged but never reports back (e.g. acceleration on the UT5 MAX, the drive-mode
    /// cap on an ST3 Pro), so their controls show what was sent instead of snapping back. Cleared on disconnect.
    @Published private(set) var sentValues: [String: Int] = [:]
    /// The last value each setting read back (not published: it only smooths over frames that omit it).
    private var lastReadValues: [String: Int] = [:]
    /// The handlebar PIN, shown for a few seconds after the owner taps Show. Never stored.
    @Published private(set) var revealedPin: String?
    /// The owner key is locked once a scooter has connected with it; changing it takes a deliberate tap.
    @Published var editingOwnerKey = false
    /// The saved scooter a tap is reconnecting to, so its row can show progress (nil once connected or cancelled).
    @Published private(set) var reconnectingSerial: String?
    /// Shown under that row once the direct reconnect has taken a while.
    @Published private(set) var reconnectHint: String?
    private var reconnectFallback: DispatchWorkItem?
    private var powerCheck: DispatchWorkItem?
    /// Name of the scooter a tap still can't reach after a while, to ask whether it's switched on.
    @Published var powerCheckName: String?
    var ownerKeyLocked: Bool { ownerKey != nil && savedScooters.contains { !$0.shared } && !editingOwnerKey }
    /// An invite that was opened (link or QR code), waiting for the person to accept it.
    @Published var pendingShare: ScooterShare?
    /// A shared scooter just added, for the "Connect to it now?" follow-up.
    @Published var justAddedShare: SavedScooter?
    /// Why an opened invite couldn't be used.
    @Published var shareError: String?

    private var scanTimeout: DispatchWorkItem?
    private var pinHide: DispatchWorkItem?
    /// A change that was in flight when the link dropped (proximity unlock can restart the scooter's Bluetooth).
    private var droppedChangeKey: String?

    private var ble: ScooterBLE?
    private var demo: DemoDriver?
    private var connectedName = ""
    /// The advertised address of the scooter being connected (for saving it), if it carried one.
    private var connectingAddress: String?
    private var savedThisConnection = false

    var ownerKey: OwnerKey? { OwnerKey(hex: ownerKeyHex.trimmingCharacters(in: .whitespaces)) }
    var isReady: Bool { if case .ready = connectionState { return true } else { return false } }
    var isDemo: Bool { mode == .demo }
    /// The saved scooter we're connected to, once its serial has been read.
    var currentSaved: SavedScooter? {
        guard let serial = readings.serial else { return nil }
        return savedScooters.first { $0.serial == Session.normalizedSerial(serial) }
    }
    /// The scooter's nickname if it has one, else its model.
    var displayName: String { currentSaved?.name ?? modelName }

    var modelName: String {
        advertisedID == 0 ? (connectedName.isEmpty ? "Scooter" : connectedName) : ModelCatalog.name(for: advertisedID)
    }
    /// The Experimental switch is shown only when this model has a control behind it.
    var hasExperimentalControls: Bool { SettingsCatalog.hasExperimental(advertisedID) }
    var settingsGroups: [(ScooterSetting.Group, [ScooterSetting])] {
        SettingsCatalog.grouped(advertisedID, includeExperimental: showExperimental)
    }

    /// A key that arrived through iCloud Keychain after launch (a new phone setting up).
    func reloadKeyIfMissing() {
        guard ownerKeyHex.isEmpty else { return }
        let k = OwnerKeyStore.load()
        if !k.isEmpty { ownerKeyHex = k }
    }

    func saveKey() { OwnerKeyStore.save(ownerKeyHex.trimmingCharacters(in: .whitespaces).uppercased()) }

    /// Some key to connect with: this phone's owner key, or a scooter someone shared.
    var hasAnyKey: Bool { ownerKey != nil || savedScooters.contains { $0.shared } }

    /// The key a saved scooter accepts: its shared key if it came from a share, else this phone's owner key.
    func key(for s: SavedScooter) -> OwnerKey? {
        s.shared ? SharedKeyStore.load(serial: s.serial) : ownerKey
    }

    // MARK: Sharing

    /// Only the owner's own scooters can be shared; a shared one can't be passed on.
    func canShare(_ s: SavedScooter) -> Bool { !s.shared && ownerKey != nil && !isDemo }

    func invite(for s: SavedScooter) -> ScooterShare? {
        guard canShare(s), let key = ownerKey else { return nil }
        let serial = s.serial
        Task { @MainActor in PresenceService.shared.markShared(serial) }
        return ScooterShare(scooter: s, key: key)
    }

    /// An invite link was opened or pasted.
    func open(inviteText text: String) {
        do {
            let share = try ScooterShare.parse(text)
            if let mine = savedScooters.first(where: { $0.serial == Session.normalizedSerial(share.serial) }), !mine.shared {
                shareError = "\(mine.name) is already one of your own scooters."
                return
            }
            pendingShare = share
        } catch let e as ScooterShare.ParseError {
            shareError = e.message
        } catch {
            shareError = ScooterShare.ParseError.unreadable.message
        }
    }

    /// The person accepted the invite: keep its key for that scooter alone.
    func acceptPendingShare() {
        guard let share = pendingShare, let key = share.ownerKey else { return }
        pendingShare = nil
        let s = share.savedScooter
        guard SharedKeyStore.save(key, serial: s.serial) else { shareError = "Couldn't store the key on this phone."; return }
        savedScooters.removeAll { $0.serial == s.serial }
        savedScooters.append(s)
        SavedScooterStore.save(savedScooters)
        status = "Added \(s.name). Scan near it to connect."
        justAddedShare = s
    }

    /// "Connect now" after adding a shared scooter: switch from the current one (a scooter talks to one phone and
    /// Cruisr to one scooter at a time), or connect if nothing is connected.
    func connectJustAdded() {
        guard let s = justAddedShare else { return }
        justAddedShare = nil
        if isReady || isDemo { switchTo(s) } else { reconnect(s) }
    }

    // MARK: Real Bluetooth

    @discardableResult
    private func makeBLE() -> ScooterBLE? {
        guard hasAnyKey else { status = "Enter a 12-hex owner key first"; return nil }
        if ownerKey != nil { saveKey() }
        if let ble { return ble }
        let ble = ScooterBLE(key: ownerKey, restoreIdentifier: ScooterBLE.appRestoreIdentifier)
        self.ble = ble
        ble.onEvent = { [weak self] event in DispatchQueue.main.async { self?.handle(event) } }
        ble.onRawBytes = { [weak self] outgoing, bytes in
            let now = Session.monotonicMillis()
            DispatchQueue.main.async { self?.frameCapture?.record(outgoing: outgoing, bytes, nowMs: now) }
        }
        _ = appStateObservers
        pollRate = 2   // a new connection starts at 2 s
        updatePollRate()
        return ble
    }

    // MARK: Poll rate

    /// Asking the scooter for its status every 2 s keeps both radios (and the app) busy. That's right while
    /// someone is looking or riding; when Cruisr is in the background and the scooter is parked, it asks less
    /// often: every 10 s while locked (an unlock still starts ride recording within seconds), every 15 s while
    /// charging (enough for the charge log and alerts).
    private var appActive = UIApplication.shared.applicationState != .background
    private lazy var appStateObservers: [NSObjectProtocol] = {
        let c = NotificationCenter.default
        return [
            c.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                self?.appActive = true; self?.updatePollRate()
            },
            c.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                self?.appActive = false; self?.updatePollRate()
            },
        ]
    }()
    private var pollRate: TimeInterval = 2

    private func updatePollRate() {
        let r = readings
        let moving = (r.speedKmh ?? 0) > 0.5
        let charging = (r.chargingStateRaw ?? 0) != 0
        let rate: TimeInterval
        if appActive || r.locked != true || moving { rate = 2 }
        else if charging { rate = 15 }
        else { rate = 10 }
        guard rate != pollRate else { return }
        pollRate = rate
        ble?.setPollInterval(rate)
    }

    func startScan() {
        guard let ble = makeBLE() else { return }
        mode = .real
        discoveries = []
        letGoName = nil
        bluetoothOff = false
        isScanning = true
        status = "Scanning…"
        ble.startScan()
        scanTimeout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.scanTimedOut() }
        scanTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)
    }

    func stopScan() {
        scanTimeout?.cancel(); scanTimeout = nil
        isScanning = false
        ble?.stopScan()
    }

    /// Nothing turned up. The usual cause: the NAVEE app (on this phone or another) still holds the scooter, and a
    /// connected scooter stops advertising.
    private func scanTimedOut() {
        guard isScanning else { return }
        stopScan()
        if discoveries.isEmpty {
            status = "No scooter found. If the NAVEE app is open, close it, then turn the scooter off and on and scan again."
        } else {
            status = "Tap your scooter to connect."
        }
    }

    /// The saved scooter a scan result is, if any.
    func saved(_ d: ScooterBLE.Discovery) -> SavedScooter? {
        if case .saved(let s) = KeyOfferPolicy.decide(peripheralID: d.id.uuidString, address: d.address, saved: savedScooters) { return s }
        return nil
    }

    /// Tapped a scan result. A saved scooter connects (and must show its saved serial); any other one waits
    /// for `confirmTarget` to be confirmed, because an unowned scooter adopts the first key it's offered.
    func connect(_ discovery: ScooterBLE.Discovery) {
        switch KeyOfferPolicy.decide(peripheralID: discovery.id.uuidString, address: discovery.address, saved: savedScooters) {
        case .saved(let s):
            guard let key = key(for: s) else { status = "No key for \(s.name) on this phone."; return }
            open(discovery, expectedSerial: s.serial, name: s.name, key: key)
        case .needsConfirmation: confirmTarget = discovery
        case .refused(let why): status = why
        }
    }

    /// The person confirmed an unsaved scooter.
    func confirmConnect(_ discovery: ScooterBLE.Discovery) {
        confirmTarget = nil
        // A shared key never goes to an unsaved scooter: only this phone's own owner key can.
        guard let key = ownerKey else { status = "Only your own owner key can be offered to a new scooter."; return }
        open(discovery, expectedSerial: nil, name: discovery.modelName, key: key)
    }

    private func open(_ d: ScooterBLE.Discovery, expectedSerial: String?, name: String, key: OwnerKey) {
        stopScan()
        connectedName = name
        // A scooter picked up already connected has no advertisement; a saved one still knows its model.
        advertisedID = d.advertisement?.productID ?? saved(d)?.modelID ?? 0
        connectingAddress = d.address
        savedThisConnection = false
        changeMessage = nil
        status = "Connecting to \(name)…"
        ble?.connect(d, modelID: advertisedID, expectedSerial: expectedSerial, key: key)
        editingOwnerKey = false
    }

    // MARK: Keeping the link across relaunches

    /// The serial of the scooter whose link Cruisr is holding (connected, or waiting to reconnect after a drop).
    /// Set once a real connection is ready; cleared when the person disconnects or the link ends for good. At
    /// launch it says which scooter to pick back up, including when iOS relaunches Cruisr in the background
    /// because that scooter sent something (Bluetooth state restoration).
    private static let heldLinkKey = "heldScooterSerial"
    private func setHeldLink(_ serial: String?) { UserDefaults.standard.set(serial, forKey: Self.heldLinkKey) }

    /// At launch, before any scene: recreate the Bluetooth central with the restore identifier and resume the
    /// scooter Cruisr was holding. iOS hands back the link it kept, if any; otherwise this is a quiet pending
    /// connect that completes when the scooter is in range. Runs only for a saved scooter with a key on this phone.
    func resumeHeldLink() {
        guard mode == .idle, let serial = UserDefaults.standard.string(forKey: Self.heldLinkKey) else {
            waitForMyScooter(); return
        }
        guard let s = savedScooters.first(where: { $0.serial == serial }), key(for: s) != nil else {
            setHeldLink(nil); waitForMyScooter(); return
        }
        reconnect(s, quietly: true)
    }

    // MARK: My scooter

    private static let myScooterKey = "myScooterSerial"
    private static let myScooterPausedKey = "myScooterPaused"

    /// The scooter this phone connects to by itself whenever it's in range (set per phone on the Connect screen).
    /// Every other saved scooter only connects when tapped, so a phone never takes a family member's scooter.
    @Published private(set) var myScooterSerial: String? = UserDefaults.standard.string(forKey: ScooterViewModel.myScooterKey)

    /// The person tapped Disconnect (or Stop) on their scooter: don't go back to it until they tap it again.
    private var myScooterPaused: Bool {
        get { UserDefaults.standard.bool(forKey: Self.myScooterPausedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.myScooterPausedKey) }
    }

    var myScooter: SavedScooter? { savedScooters.first { $0.serial == myScooterSerial } }

    func setMyScooter(_ s: SavedScooter?) {
        myScooterSerial = s?.serial
        UserDefaults.standard.set(s?.serial, forKey: Self.myScooterKey)
        myScooterPaused = false
        waitForMyScooter()
    }

    /// Nothing connected or on its way: quietly wait for my scooter, which connects as soon as it's on, in range
    /// and free (if someone else's phone has it, as soon as they let go).
    func waitForMyScooter() {
        guard !isDemo, !isReady, reconnectingSerial == nil, !isScanning, !myScooterPaused,
              let s = myScooter, key(for: s) != nil else { return }
        reconnect(s, quietly: true)
    }

    /// Cruisr is picking a scooter back up without the person having tapped it (see `waitingScooter`).
    @Published private(set) var waitingByItself = false

    /// Reconnect to a saved scooter by its identifier, without scanning. The connect waits until it's in range.
    /// `quietly` (the launch resume) skips the fallback scan and the "is it switched on?" prompt.
    func reconnect(_ s: SavedScooter, quietly: Bool = false) {
        guard let id = UUID(uuidString: s.peripheralID) else {
            status = "Scan to find \(s.name) again"; startScan(); return
        }
        guard let key = key(for: s) else { status = "No key for \(s.name) on this phone."; return }
        guard let ble = makeBLE() else { return }
        if !quietly, s.serial == myScooterSerial { myScooterPaused = false }
        mode = .real
        connectedName = s.name
        advertisedID = s.modelID
        connectingAddress = s.address
        savedThisConnection = false
        changeMessage = nil
        status = "Waiting for \(s.name)…"
        reconnectingSerial = s.serial
        reconnectHint = nil
        waitingByItself = quietly
        letGoName = nil
        ble.connect(savedPeripheralID: id, modelID: s.modelID, expectedSerial: s.serial, key: key)
        guard !quietly else { return }
        // The direct reconnect waits silently for as long as it takes, and never completes if iOS has given the
        // scooter a new Bluetooth identifier. After a few seconds, also scan, and connect to it if it turns up
        // under a different identifier.
        reconnectFallback?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.reconnectingSerial == s.serial, !self.isReady else { return }
            self.reconnectHint = String(localized: "Still looking for \(s.name). Make sure it's switched on and nearby, and that no other phone (the NAVEE app, or someone else's Cruisr) is connected to it.")
            self.ble?.startScan()
            // An open scan keeps the radio busy; the direct connect keeps waiting without it, so stop scanning after
            // half a minute if the scooter still hasn't turned up.
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
                guard let self, self.reconnectingSerial == s.serial, !self.isReady, !self.isScanning else { return }
                self.ble?.stopScan()
            }
        }
        reconnectFallback = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
        // A scooter that has switched itself off is the usual reason: ask.
        powerCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, self.reconnectingSerial == s.serial, !self.isReady else { return }
            self.powerCheckName = s.name
        }
        powerCheck = check
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: check)
    }

    func rename(_ s: SavedScooter, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = savedScooters.firstIndex(where: { $0.serial == s.serial }) else { return }
        savedScooters[i].name = trimmed.isEmpty ? ModelCatalog.name(for: s.modelID) : trimmed
        savedScooters[i].customName = !trimmed.isEmpty
        SavedScooterStore.save(savedScooters)
        if currentSaved?.serial == s.serial { connectedName = savedScooters[i].name }
        // The owner's name for it goes to the phones it's shared with.
        if !s.shared { let renamed = savedScooters[i]; Task { @MainActor in PresenceService.shared.nameChanged(renamed) } }
    }

    /// The owner renamed a scooter shared with this phone: follow it, unless it was named here.
    func adoptOwnerName(serial: String, name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = savedScooters.firstIndex(where: { $0.serial == serial }),
              savedScooters[i].shared, !savedScooters[i].customName, savedScooters[i].name != trimmed else { return }
        savedScooters[i].name = trimmed
        SavedScooterStore.save(savedScooters)
        if currentSaved?.serial == serial { connectedName = trimmed }
    }

    /// Stop waiting for a saved scooter: one the person tapped, or one Cruisr is picking back up by itself after
    /// the link dropped. Lets go of it completely, so another phone (someone in the family) can connect.
    func cancelReconnect() {
        disconnectByPerson()
    }

    /// The saved scooter this iPhone is waiting for, while not connected. Until it connects or the person stops
    /// it, Cruisr takes the scooter the moment it's free, so no one else's phone can connect to it.
    /// Only when Cruisr is doing it by itself (after a drop, or resuming at launch), not right after a tap.
    var waitingScooter: SavedScooter? {
        guard waitingByItself, !isReady, let serial = reconnectingSerial else { return nil }
        return savedScooters.first { $0.serial == serial }
    }

    /// Drop the current scooter and connect to another saved one.
    func switchTo(_ s: SavedScooter) {
        disconnect()
        reconnect(s)
    }

    /// The scooter Siri and Shortcuts reconnect to: the one used last, or the only one saved.
    var lastUsedScooter: SavedScooter? {
        let last = UserDefaults.standard.string(forKey: "lastScooterSerial")
        return savedScooters.first { $0.serial == last } ?? (savedScooters.count == 1 ? savedScooters.first : nil)
    }

    func forget(_ s: SavedScooter) {
        if s.serial == myScooterSerial { setMyScooter(nil) }
        if s.shared { SharedKeyStore.delete(serial: s.serial) }
        savedScooters.removeAll { $0.serial == s.serial }
        SavedScooterStore.save(savedScooters)
    }

    /// A scooter added or renamed on another device, from iCloud. Its key doesn't come with it.
    func applyScooterFromCloud(_ incoming: SavedScooter) {
        savedScooters = SavedScooter.merging(incoming, into: savedScooters)
        SavedScooterStore.save(savedScooters, fromCloud: true)
        if currentSaved?.serial == incoming.serial { connectedName = incoming.name }
    }

    /// A scooter forgotten on another device. The one connected now stays until it disconnects.
    func removeScooterFromCloud(serial: String) {
        guard let s = savedScooters.first(where: { $0.serial == serial }), currentSaved?.serial != serial else { return }
        if s.shared { SharedKeyStore.delete(serial: s.serial) }
        savedScooters.removeAll { $0.serial == serial }
        SavedScooterStore.save(savedScooters, fromCloud: true)
    }

    // MARK: Readings, paced

    /// The scooter reports several times a second, and every report used to redraw every screen (which made
    /// open menus flash and kept the CPU busy). Now: an identical report changes nothing; a change to anything
    /// that isn't fast-moving telemetry (lock, charging, a setting, the battery percent) shows at once; and the
    /// telemetry (voltage, current, speed, temperature, range) shows at most `telemetryInterval` apart, always
    /// ending on the latest values.
    private var pendingReadings: Readings?
    private var lastReadingsPublish = Date.distantPast
    private var readingsFlushScheduled = false
    private let telemetryInterval: TimeInterval = 0.5

    private func publishReadings(_ r: Readings) {
        guard r != readings else { pendingReadings = nil; return }
        if Self.slowFields(r) != Self.slowFields(readings) || Date().timeIntervalSince(lastReadingsPublish) >= telemetryInterval {
            pendingReadings = nil
            lastReadingsPublish = Date()
            readings = r
            updatePollRate()
            return
        }
        pendingReadings = r
        guard !readingsFlushScheduled else { return }
        readingsFlushScheduled = true
        let wait = max(0.05, telemetryInterval - Date().timeIntervalSince(lastReadingsPublish))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            guard let self else { return }
            self.readingsFlushScheduled = false
            guard let p = self.pendingReadings else { return }
            self.pendingReadings = nil
            self.lastReadingsPublish = Date()
            if p != self.readings { self.readings = p }
        }
    }

    /// Readings without the fields that change on almost every report.
    private static func slowFields(_ r: Readings) -> Readings {
        var x = r
        x.voltage = nil; x.current = nil; x.power = nil; x.temperature = nil
        x.speedKmh = nil; x.remainingRangeKm = nil; x.tripKm = nil; x.tripMinutes = nil; x.avgSpeedKmh = nil
        return x
    }

    private func rememberConnectedScooter() {
        guard mode == .real, !savedThisConnection, isReady, let serial = readings.serial, !serial.isEmpty,
              let id = ble?.peripheralID else { return }
        savedThisConnection = true
        // Keep a nickname the person gave it.
        let name = savedScooters.first { $0.serial == Session.normalizedSerial(serial) }?.name ?? connectedName
        let s = SavedScooter(peripheralID: id.uuidString, address: connectingAddress, serial: serial,
                             modelID: advertisedID, name: name)
        savedScooters = KeyOfferPolicy.remember(s, in: savedScooters)
        SavedScooterStore.save(savedScooters)
        UserDefaults.standard.set(s.serial, forKey: "lastScooterSerial")
        setHeldLink(s.serial)
    }

    // MARK: Demo

    /// Starts the demo as the model last picked (the UT5 MAX until another is chosen).
    func startDemo(modelID: Int = DemoDriver.savedModelID) {
        mode = .demo
        let d = DemoDriver(modelID: modelID)
        demo = d
        advertisedID = modelID
        connectedName = ModelCatalog.name(for: modelID)
        d.onState = { [weak self] s in DispatchQueue.main.async { self?.setState(s) } }
        d.onReadings = { [weak self] r in DispatchQueue.main.async { self?.publishReadings(r) } }
        d.onChange = { [weak self] o in DispatchQueue.main.async { self?.changeFinished(o) } }
        d.onPin = { [weak self] p in DispatchQueue.main.async { self?.pinRevealed(p) } }
        d.start()
    }

    /// Restarts the demo as another model, so its controls (that model's rules) can be seen. Stays in demo mode
    /// throughout; the simulated ride, charge and settings start fresh.
    func switchDemoModel(to modelID: Int) {
        guard isDemo, modelID != advertisedID else { return }
        DemoDriver.savedModelID = modelID
        demo?.stop(); demo = nil
        hidePin()
        lastChangeKey = nil; droppedChangeKey = nil; changeMessage = nil
        pendingReadings = nil
        readings = Readings()
        startDemo(modelID: modelID)
    }

    var demoRiding: Bool { demo?.isRiding ?? false }
    var demoCharging: Bool { demo?.isCharging ?? false }
    func setDemoRiding(_ on: Bool) { demo?.setRiding(on); objectWillChange.send() }
    func setDemoCharging(_ on: Bool) { demo?.setCharging(on); objectWillChange.send() }

    // MARK: Shared controls

    /// The person tapped Disconnect (or Stop): Cruisr lets go of the scooter and won't take it back until they tap it
    /// again, so someone else's phone can connect. Says so on the connect screen.
    func disconnectByPerson() {
        let name = mode == .real ? (currentSaved?.name ?? waitingScooter?.name) : nil
        let serial = currentSaved?.serial ?? reconnectingSerial
        disconnect()
        letGoName = name
        if let serial, serial == myScooterSerial {
            myScooterPaused = true      // let go of my scooter: stay off it until tapped
        } else {
            waitForMyScooter()          // done with another scooter: go back to waiting for mine
        }
    }

    /// The scooter the person just disconnected from, for the note at the top of the connect screen. Cleared when
    /// they connect, scan or tap a scooter.
    @Published var letGoName: String?

    func disconnect() {
        reconnectFallback?.cancel(); powerCheck?.cancel(); powerCheckName = nil; reconnectingSerial = nil; reconnectHint = nil
        waitingByItself = false
        stopScan()
        discoveries = []
        hidePin()
        lastChangeKey = nil; droppedChangeKey = nil
        ble?.disconnect(); ble = nil
        setHeldLink(nil)
        changeMessage = nil
        demo?.stop(); demo = nil
        mode = .idle
        connectionState = .idle
        pendingReadings = nil
        readings = Readings()
        advertisedID = 0
        status = "Not connected"
    }

    /// Lock or unlock. The session sends it only when the scooter has just reported a fresh status and that
    /// it's stopped; otherwise `changeMessage` says why.
    func setLocked(_ locked: Bool) {
        changeMessage = locked ? "Locking…" : "Unlocking…"
        switch mode {
        case .real: ble?.setLocked(locked)
        case .demo: if let why = demo?.setLocked(locked) { changeMessage = why.description }
        case .idle: break
        }
    }

    func apply(_ setting: ScooterSetting, value: Int) {
        lastChangeKey = setting.key
        changeMessage = "Sending \(setting.label)…"
        switch mode {
        case .demo: if let why = demo?.apply(setting, value: value) { changeMessage = why.description }
        case .real: ble?.apply(setting, value: value)
        case .idle: break
        }
    }

    /// Set the 4-digit handlebar PIN (0-9 each). Goes through the same gate as a control change; the result
    /// comes back through `changeFinished`. The PIN is never stored or echoed.
    func setPin(_ digits: [Int]) {
        changeMessage = "Setting handlebar PIN…"
        switch mode {
        case .real: ble?.setPin(digits)
        case .demo: if let why = demo?.setPin(digits) { changeMessage = why.description }
        case .idle: changeMessage = ChangeRefusal.notReady.description
        }
    }

    func clearPin() {
        changeMessage = "Turning off the handlebar PIN…"
        switch mode {
        case .real: ble?.clearPin()
        case .demo: if let why = demo?.clearPin() { changeMessage = why.description }
        case .idle: changeMessage = ChangeRefusal.notReady.description
        }
    }

    // MARK: Scheduled charging

    /// The scooter offers scheduled charging (the UT5 MAX and the models the official app offers it on; not the ST3 Pro).
    var canScheduleCharging: Bool {
        SettingsCatalog.setting("timed_charging")?.rules[advertisedID] != nil
    }

    /// The start the scooter holds, converted from its local seconds with this phone's time zone.
    var chargeStart: Date? {
        guard let local = readings.chargeStartLocal else { return nil }
        let guess = Date(timeIntervalSince1970: TimeInterval(local))
        return guess.addingTimeInterval(-TimeInterval(TimeZone.current.secondsFromGMT(for: guess)))
    }

    var scheduledChargingOn: Bool { (currentValue(SettingsCatalog.setting("timed_charging")!) ?? 0) == 1 }

    /// Set when charging starts (within 48 hours); sets the scooter's clock to this phone's first.
    func setChargeStart(_ date: Date) {
        let tz = TimeZone.current.secondsFromGMT(for: date)
        let secs = Int64(date.timeIntervalSince1970)
        lastChangeKey = "charge_start"
        changeMessage = "Setting the start time…"
        switch mode {
        case .real: ble?.setChargeStart(unixSeconds: secs, tzOffsetSeconds: tz)
        case .demo: if let why = demo?.setChargeStart(unixSeconds: secs, tzOffsetSeconds: tz) { changeMessage = why.description }
        case .idle: changeMessage = ChangeRefusal.notReady.description
        }
    }

    /// Whether the scooter reports a handlebar PIN turned on (nil until it has said).
    var pinEnabled: Bool? { readings.pinEnabled }

    /// Ask the scooter for the PIN and show it for 15 seconds.
    func revealPin() {
        switch mode {
        case .real: ble?.revealPin()
        case .demo: demo?.revealPin()
        case .idle: changeMessage = ChangeRefusal.notReady.description
        }
    }

    func hidePin() {
        pinHide?.cancel(); pinHide = nil
        revealedPin = nil
    }

    private func pinRevealed(_ digits: [Int]?) {
        guard let digits else { revealedPin = nil; changeMessage = "The scooter didn't report a PIN"; return }
        revealedPin = digits.map(String.init).joined()
        pinHide?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.revealedPin = nil }
        pinHide = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }

    /// Why the PIN can't be set right now (nil = it can), for disabling the UI with a reason. Demo always allows.
    var pinRefusal: ChangeRefusal? {
        guard mode != .demo else { return nil }
        guard isReady else { return .notReady }
        return nil
    }

    /// Release / unbind the connected scooter. On success it becomes unowned, so we also forget it locally.
    func release() {
        changeMessage = "Releasing the scooter…"
        switch mode {
        case .real: ble?.release()
        case .demo: if let why = demo?.release() { changeMessage = why.description }
        case .idle: changeMessage = ChangeRefusal.notReady.description
        }
    }

    /// Same readiness check as the PIN, for the release screen.
    var releaseRefusal: ChangeRefusal? { pinRefusal }

    /// Start recording Bluetooth traffic for the guided model check (secrets are dropped as it records).
    func startFrameCapture() { frameCapture = ModelCheck.FrameCapture(startMs: Session.monotonicMillis()) }
    /// Stop recording and hand back what was kept.
    func stopFrameCapture() -> ModelCheck.FrameCapture? { defer { frameCapture = nil }; return frameCapture }

    private func changeFinished(_ o: ChangeOutcome) {
        switch o {
        case .confirmed(let key, _): lastChangeResult = ChangeResult(key: key, outcome: "confirmed")
        case .acknowledged(let key, _): lastChangeResult = ChangeResult(key: key, outcome: "acknowledged")
        case .failed(let key, _, let reason): lastChangeResult = ChangeResult(key: key, outcome: "failed: \(reason)")
        }
        switch o {
        case .confirmed(let key, let value):
            droppedChangeKey = nil
            if key == "display_units" { useMetric = value == 1 }
            changeMessage = "\(label(key)) confirmed by the scooter"
        case .acknowledged(let key, let value):
            if key == "release" {
                // The scooter is now unowned. Forget it locally and drop the connection.
                if let serial = readings.serial { savedScooters.removeAll { $0.serial == serial }; SavedScooterStore.save(savedScooters) }
                changeMessage = "Released. The scooter is now unowned — add it in the NAVEE app (or re-bind here) before leaving it."
                disconnect()
            } else {
                sentValues[key] = value
                if key == "display_units" { useMetric = value == 1 }
                changeMessage = "\(label(key)) sent; the scooter doesn't report it back"
            }
        case .failed(let key, _, let reason):
            changeMessage = "\(label(key)) didn't take: \(reason)"
        }
    }

    /// After a reconnect, the first status read tells whether a change that was in flight when the link dropped took.
    private func confirmDroppedChange() {
        guard let key = droppedChangeKey, let setting = SettingsCatalog.setting(key),
              let value = currentValue(setting) else { return }
        droppedChangeKey = nil
        changeMessage = "\(label(key)) is now \(value == 0 ? "off" : "on"), per the scooter"
    }

    private func label(_ key: String) -> String {
        switch key {
        case "lock": return "Lock"
        case "pin": return "Handlebar PIN"
        case "pin_off": return "Handlebar PIN (off)"
        case "release": return "Release"
        case "charge_start": return "Charge start time"
        default: return SettingsCatalog.setting(key)?.label ?? key
        }
    }

    /// Current value of a setting for the UI, read back from live readings (nil if not reported).
    func currentValue(_ setting: ScooterSetting) -> Int? {
        // Some frames don't carry every setting; keep showing the last value read rather than flicking back to
        // the first option (or blank) between frames, which made open menus flash.
        if let v = readings.value(forReadback: setting.readback) {
            lastReadValues[setting.key] = v
            return v
        }
        return sentValues[setting.key] ?? lastReadValues[setting.key]
    }

    // MARK: Event handling

    private func setState(_ s: SessionState) {
        connectionState = s
        switch s {
        case .idle: status = "Not connected"; sentValues = [:]; lastReadValues = [:]
        case .authenticating: status = "Checking owner…"
        case .ready:
            status = "Connected to \(modelName)"
            reconnectFallback?.cancel(); powerCheck?.cancel(); powerCheckName = nil; reconnectingSerial = nil; reconnectHint = nil
            waitingByItself = false
            discoveries = []   // the scan list is stale once connected
        case .failed(let m):
            status = m
            if mode == .real { setHeldLink(nil) }   // wrong key or serial: don't pick it back up at launch
        }
    }

    private func handle(_ event: ScooterBLE.Event) {
        switch event {
        case .poweredOff:
            bluetoothOff = true; status = "Bluetooth is off or not permitted"
        case .discovered(let d):
            if let i = discoveries.firstIndex(where: { $0.id == d.id }) { discoveries[i] = d }
            else { discoveries.append(d) }
            discoveries.sort { $0.rssi > $1.rssi }
            // The scooter being reconnected showed up under a new identifier: connect to it there instead.
            if let serial = reconnectingSerial, !isReady, let s = saved(d), s.serial == serial,
               d.id.uuidString != s.peripheralID, let key = key(for: s) {
                reconnectFallback?.cancel()
                ble?.disconnect()
                open(d, expectedSerial: s.serial, name: s.name, key: key)
            }
        case .stateChanged(let s): setState(s)
        case .readings(let r):
            publishReadings(r); rememberConnectedScooter()
            // The app's units are the rider's own choice (App settings). They used to follow the scooter's units
            // flag on every status read, which overwrote a choice of miles whenever the scooter reported km.
            confirmDroppedChange()
        case .changeRefused(let why):
            changeMessage = why.description
            lastChangeResult = ChangeResult(key: lastChangeKey ?? "", outcome: "refused: \(why.description)")
        case .changeFinished(let o): changeFinished(o)
        case .pinRevealed(let digits): pinRevealed(digits)
        case .reconnecting:
            connectionState = .idle
            hidePin()
            if let key = lastChangeKey, changeMessage?.hasPrefix("Sending") == true {
                // Proximity unlock in particular can make the scooter restart Bluetooth right after the change.
                droppedChangeKey = key
                changeMessage = "\(label(key)) sent; the connection dropped. Reconnecting to confirm…"
            }
            status = "Connection lost. Reconnecting to \(connectedName) when it's in range…"
            // Show it on the connect screen (and let the person stop it): while this iPhone waits, the scooter
            // goes straight back to it whenever it's free, and nobody else can connect.
            if let s = currentSaved {
                reconnectingSerial = s.serial
                waitingByItself = true
                reconnectHint = String(localized: "Reconnecting by itself when it's in range. Tap to stop, so someone else can connect.")
            }
        case .disconnected(let e):
            connectionState = .idle
            setHeldLink(nil)
            status = e == nil ? "Disconnected" : "Disconnected: \(e!.localizedDescription)"
        }
    }
}
