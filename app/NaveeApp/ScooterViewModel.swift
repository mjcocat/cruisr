import Foundation
import Combine
import NaveeCore
import NaveeBLE

/// Bridges the NaveeBLE transport + NaveeCore Session into SwiftUI. The real logic lives in NaveeCore
/// (tested on CI); this just republishes events on the main thread for the views.
final class ScooterViewModel: ObservableObject {
    @Published var ownerKeyHex: String = UserDefaults.standard.string(forKey: "ownerKeyHex") ?? ""
    @Published var discoveries: [ScooterBLE.Discovery] = []
    @Published var connectionState: SessionState = .idle
    @Published var readings = Readings()
    @Published var advertisedID: Int = 0
    @Published var status: String = "Not connected"
    @Published var bluetoothOff = false

    private var ble: ScooterBLE?
    private var connectedName: String = ""

    var ownerKey: OwnerKey? { OwnerKey(hex: ownerKeyHex.trimmingCharacters(in: .whitespaces)) }
    var isReady: Bool { if case .ready = connectionState { return true } else { return false } }
    var modelName: String { advertisedID == 0 ? (connectedName.isEmpty ? "Scooter" : connectedName) : ModelCatalog.name(for: advertisedID) }

    func saveKey() { UserDefaults.standard.set(ownerKeyHex.trimmingCharacters(in: .whitespaces), forKey: "ownerKeyHex") }

    /// Start scanning. Requires a valid owner key (used once we connect).
    func startScan() {
        guard let key = ownerKey else { status = "Enter a 12-hex owner key first"; return }
        saveKey()
        discoveries = []
        bluetoothOff = false
        let ble = ScooterBLE(key: key)
        self.ble = ble
        ble.onEvent = { [weak self] event in
            DispatchQueue.main.async { self?.handle(event) }
        }
        status = "Scanning…"
        ble.startScan()
    }

    func connect(_ discovery: ScooterBLE.Discovery) {
        connectedName = discovery.modelName
        advertisedID = discovery.advertisement?.productID ?? 0
        status = "Connecting to \(discovery.modelName)…"
        ble?.connect(discovery)
    }

    func disconnect() {
        ble?.disconnect()
        ble = nil
        connectionState = .idle
        readings = Readings()
        status = "Not connected"
    }

    func setLocked(_ locked: Bool) { ble?.setLocked(locked) }

    private func handle(_ event: ScooterBLE.Event) {
        switch event {
        case .poweredOff:
            bluetoothOff = true
            status = "Bluetooth is off or not permitted"
        case .discovered(let d):
            if let i = discoveries.firstIndex(where: { $0.id == d.id }) { discoveries[i] = d }
            else { discoveries.append(d) }
            discoveries.sort { $0.rssi > $1.rssi }
        case .stateChanged(let s):
            connectionState = s
            switch s {
            case .idle: status = "Not connected"
            case .authenticating: status = "Checking owner…"
            case .ready: status = "Connected to \(modelName)"
            case .failed(let m): status = m
            }
        case .readings(let r):
            readings = r
        case .disconnected(let e):
            if case .ready = connectionState {} // keep last readings visible
            connectionState = .idle
            status = e == nil ? "Disconnected" : "Disconnected: \(e!.localizedDescription)"
        }
    }
}
