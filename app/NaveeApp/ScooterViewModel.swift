import Foundation
import Combine
import NaveeCore
import NaveeBLE

/// Bridges NaveeBLE + NaveeCore into SwiftUI. Real logic lives in NaveeCore (tested on CI); this republishes
/// events on the main thread. Supports a real Bluetooth connection and an on-device demo (FakeScooter).
final class ScooterViewModel: ObservableObject {
    enum Mode { case idle, real, demo }

    @Published var ownerKeyHex: String = UserDefaults.standard.string(forKey: "ownerKeyHex") ?? ""
    @Published var discoveries: [ScooterBLE.Discovery] = []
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

    var ownerKey: OwnerKey? { OwnerKey(hex: ownerKeyHex.trimmingCharacters(in: .whitespaces)) }
    var isReady: Bool { if case .ready = connectionState { return true } else { return false } }
    var isDemo: Bool { mode == .demo }
    var modelName: String {
        advertisedID == 0 ? (connectedName.isEmpty ? "Scooter" : connectedName) : ModelCatalog.name(for: advertisedID)
    }
    var settingsGroups: [(ScooterSetting.Group, [ScooterSetting])] { SettingsCatalog.grouped(advertisedID) }

    func saveKey() { UserDefaults.standard.set(ownerKeyHex.trimmingCharacters(in: .whitespaces), forKey: "ownerKeyHex") }

    // MARK: Real Bluetooth

    func startScan() {
        guard let key = ownerKey else { status = "Enter a 12-hex owner key first"; return }
        saveKey()
        mode = .real
        discoveries = []
        bluetoothOff = false
        let ble = ScooterBLE(key: key)
        self.ble = ble
        ble.onEvent = { [weak self] event in DispatchQueue.main.async { self?.handle(event) } }
        status = "Scanning…"
        ble.startScan()
    }

    func connect(_ discovery: ScooterBLE.Discovery) {
        connectedName = discovery.modelName
        advertisedID = discovery.advertisement?.productID ?? 0
        status = "Connecting to \(discovery.modelName)…"
        ble?.connect(discovery)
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
        d.start()
    }

    var demoRiding: Bool { demo?.isRiding ?? false }
    var demoCharging: Bool { demo?.isCharging ?? false }
    func setDemoRiding(_ on: Bool) { demo?.setRiding(on); objectWillChange.send() }
    func setDemoCharging(_ on: Bool) { demo?.setCharging(on); objectWillChange.send() }

    // MARK: Shared controls

    func disconnect() {
        ble?.disconnect(); ble = nil
        demo?.stop(); demo = nil
        mode = .idle
        connectionState = .idle
        readings = Readings()
        advertisedID = 0
        status = "Not connected"
    }

    func setLocked(_ locked: Bool) {
        switch mode {
        case .real: ble?.setLocked(locked)
        case .demo: demo?.setLocked(locked)
        case .idle: break
        }
    }

    func apply(_ setting: ScooterSetting, value: Int) {
        if setting.key == "display_units" { useMetric = value == 1 }
        switch mode {
        case .demo: demo?.apply(setting, value: value)
        case .real: ble?.apply(setting, value: value)
        case .idle: break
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
        case .readings(let r): readings = r
        case .disconnected(let e):
            connectionState = .idle
            status = e == nil ? "Disconnected" : "Disconnected: \(e!.localizedDescription)"
        }
    }
}
