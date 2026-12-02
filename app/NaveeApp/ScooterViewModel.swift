import Foundation
import Combine
import NaveeCore
import NaveeBLE

/// Bridges NaveeBLE + NaveeCore into SwiftUI. Real logic lives in NaveeCore (tested on CI); this republishes
/// events on the main thread. Supports a real Bluetooth connection and an on-device demo (FakeScooter).
final class ScooterViewModel: ObservableObject {
    enum Mode { case idle, real, demo }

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
    /// The app's display units. Its own preference (default: miles), so it never flips back to km/h when the
    /// app is reinstalled or a scooter/demo reports metric. Changing the scooter's "Display units" setting
    /// in the app updates this too.
    @Published var useMetric: Bool = UserDefaults.standard.object(forKey: "units.metric") as? Bool ?? false {
        didSet { UserDefaults.standard.set(useMetric, forKey: "units.metric") }
    }

    private var ble: ScooterBLE?
    private var demo: DemoDriver?
    private var connectedName = ""
    /// The advertised address of the scooter being connected (for saving it), if it carried one.
    private var connectingAddress: String?
    private var savedThisConnection = false

    var ownerKey: OwnerKey? { OwnerKey(hex: ownerKeyHex.trimmingCharacters(in: .whitespaces)) }
    var isReady: Bool { if case .ready = connectionState { return true } else { return false } }
    var isDemo: Bool { mode == .demo }
    var modelName: String {
        advertisedID == 0 ? (connectedName.isEmpty ? "Scooter" : connectedName) : ModelCatalog.name(for: advertisedID)
    }
    var settingsGroups: [(ScooterSetting.Group, [ScooterSetting])] {
        SettingsCatalog.grouped(advertisedID, includeExperimental: showExperimental)
    }

    func saveKey() { OwnerKeyStore.save(ownerKeyHex.trimmingCharacters(in: .whitespaces).uppercased()) }

    // MARK: Real Bluetooth

    @discardableResult
    private func makeBLE() -> ScooterBLE? {
        guard let key = ownerKey else { status = "Enter a 12-hex owner key first"; return nil }
        saveKey()
        if let ble { return ble }
        let ble = ScooterBLE(key: key)
        self.ble = ble
        ble.onEvent = { [weak self] event in DispatchQueue.main.async { self?.handle(event) } }
        return ble
    }

    func startScan() {
        guard let ble = makeBLE() else { return }
        mode = .real
        discoveries = []
        bluetoothOff = false
        status = "Scanning…"
        ble.startScan()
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
        case .saved(let s): open(discovery, expectedSerial: s.serial, name: s.name)
        case .needsConfirmation: confirmTarget = discovery
        case .refused(let why): status = why
        }
    }

    /// The person confirmed an unsaved scooter.
    func confirmConnect(_ discovery: ScooterBLE.Discovery) {
        confirmTarget = nil
        open(discovery, expectedSerial: nil, name: discovery.modelName)
    }

    private func open(_ d: ScooterBLE.Discovery, expectedSerial: String?, name: String) {
        connectedName = name
        advertisedID = d.advertisement?.productID ?? 0
        connectingAddress = d.address
        savedThisConnection = false
        changeMessage = nil
        status = "Connecting to \(name)…"
        ble?.connect(d, expectedSerial: expectedSerial)
    }

    /// Reconnect to a saved scooter by its identifier, without scanning. The connect waits until it's in range.
    func reconnect(_ s: SavedScooter) {
        guard let id = UUID(uuidString: s.peripheralID) else {
            status = "Scan to find \(s.name) again"; startScan(); return
        }
        guard let ble = makeBLE() else { return }
        mode = .real
        connectedName = s.name
        advertisedID = s.modelID
        connectingAddress = s.address
        savedThisConnection = false
        changeMessage = nil
        status = "Waiting for \(s.name)…"
        ble.connect(savedPeripheralID: id, modelID: s.modelID, expectedSerial: s.serial)
    }

    func forget(_ s: SavedScooter) {
        savedScooters.removeAll { $0.serial == s.serial }
        SavedScooterStore.save(savedScooters)
    }

    private func rememberConnectedScooter() {
        guard mode == .real, !savedThisConnection, isReady, let serial = readings.serial, !serial.isEmpty,
              let id = ble?.peripheralID else { return }
        savedThisConnection = true
        let s = SavedScooter(peripheralID: id.uuidString, address: connectingAddress, serial: serial,
                             modelID: advertisedID, name: connectedName)
        savedScooters = KeyOfferPolicy.remember(s, in: savedScooters)
        SavedScooterStore.save(savedScooters)
    }

    // MARK: Demo

    func startDemo() {
        mode = .demo
        let d = DemoDriver()
        demo = d
        advertisedID = DemoDriver.modelID
        connectedName = ModelCatalog.name(for: DemoDriver.modelID)
        d.onState = { [weak self] s in DispatchQueue.main.async { self?.setState(s) } }
        d.onReadings = { [weak self] r in DispatchQueue.main.async { self?.readings = r } }
        d.onChange = { [weak self] o in DispatchQueue.main.async { self?.changeFinished(o) } }
        d.start()
    }

    var demoRiding: Bool { demo?.isRiding ?? false }
    var demoCharging: Bool { demo?.isCharging ?? false }
    func setDemoRiding(_ on: Bool) { demo?.setRiding(on); objectWillChange.send() }
    func setDemoCharging(_ on: Bool) { demo?.setCharging(on); objectWillChange.send() }

    // MARK: Shared controls

    func disconnect() {
        ble?.disconnect(); ble = nil
        changeMessage = nil
        demo?.stop(); demo = nil
        mode = .idle
        connectionState = .idle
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

    private func changeFinished(_ o: ChangeOutcome) {
        switch o {
        case .confirmed(let key, let value):
            if key == "display_units" { useMetric = value == 1 }
            changeMessage = "\(label(key)) confirmed by the scooter"
        case .acknowledged(let key, _):
            if key == "release" {
                // The scooter is now unowned. Forget it locally and drop the connection.
                if let serial = readings.serial { savedScooters.removeAll { $0.serial == serial }; SavedScooterStore.save(savedScooters) }
                changeMessage = "Released. The scooter is now unowned — add it in the NAVEE app (or re-bind here) before leaving it."
                disconnect()
            } else {
                changeMessage = "\(label(key)) sent; the scooter doesn't report it back"
            }
        case .failed(let key, _, let reason):
            changeMessage = "\(label(key)) didn't take: \(reason)"
        }
    }

    private func label(_ key: String) -> String {
        switch key {
        case "lock": return "Lock"
        case "pin": return "Handlebar PIN"
        case "pin_off": return "Handlebar PIN (off)"
        case "release": return "Release"
        default: return SettingsCatalog.setting(key)?.label ?? key
        }
    }

    /// Current value of a setting for the UI, read back from live readings (nil if not reported).
    func currentValue(_ setting: ScooterSetting) -> Int? { readings.value(forReadback: setting.readback) }

    // MARK: Event handling

    private func setState(_ s: SessionState) {
        connectionState = s
        switch s {
        case .idle: status = "Not connected"
        case .authenticating: status = "Checking owner…"
        case .ready: status = "Connected to \(modelName)"
        case .failed(let m): status = m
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
        case .stateChanged(let s): setState(s)
        case .readings(let r): readings = r; rememberConnectedScooter()
        case .changeRefused(let why): changeMessage = why.description
        case .changeFinished(let o): changeFinished(o)
        case .reconnecting:
            connectionState = .idle
            status = "Connection lost. Reconnecting to \(connectedName) when it's in range…"
        case .disconnected(let e):
            connectionState = .idle
            status = e == nil ? "Disconnected" : "Disconnected: \(e!.localizedDescription)"
        }
    }
}
