// CoreBluetooth transport for NaveeCore. This is the only platform-specific file: it connects to the
// scooter, subscribes to notifications, and bridges bytes to and from a NaveeCore.Session.
//
// On Linux (where CoreBluetooth is unavailable) the whole file compiles away, so NaveeCore and its tests
// still build and run. The real connection runs on macOS/iOS — which is where you'll point it at the
// actual scooters.

#if canImport(CoreBluetooth)
import CoreBluetooth
import Foundation
import NaveeCore

public final class ScooterBLE: NSObject, SessionTransport {
    // GATT identifiers, from Volt's BleController.
    public static let serviceUUID = CBUUID(string: "0000D0FF-3C17-D293-8E48-14FE2E4DA212")
    public static let writeUUID = CBUUID(string: "0000B002-0000-1000-8000-00805F9B34FB")
    public static let notifyUUID = CBUUID(string: "0000B003-0000-1000-8000-00805F9B34FB")

    public struct Discovery: Identifiable {
        public let peripheral: CBPeripheral
        public let name: String
        public let advertisement: Advertisement?
        public let rssi: Int
        public var id: UUID { peripheral.identifier }
        public var modelName: String {
            advertisement.map { ModelCatalog.name(for: $0.productID) } ?? (name.isEmpty ? "NAVEE scooter" : name)
        }
    }

    public enum Event {
        case poweredOff
        case discovered(Discovery)
        case stateChanged(SessionState)
        case readings(Readings)
        case disconnected(Error?)
    }

    public var onEvent: ((Event) -> Void)?

    private let key: OwnerKey
    private let queue = DispatchQueue(label: "navee.ble")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var session: Session?
    private var pollTimer: DispatchSourceTimer?
    private var wantScan = false

    public init(key: OwnerKey) {
        self.key = key
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    /// Begin scanning for NAVEE scooters. Discovered peripherals arrive via `.discovered`. If Bluetooth isn't
    /// powered on yet, the scan starts as soon as it is.
    public func startScan() {
        wantScan = true
        guard central.state == .poweredOn else { return }
        // Pass nil services so we also catch scooters that advertise only a name; we filter in the delegate.
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
    }

    public func stopScan() {
        wantScan = false
        central.stopScan()
    }

    /// Connect to a discovered peripheral and run the owner handshake.
    public func connect(_ discovery: Discovery) {
        stopScan()
        peripheral = discovery.peripheral
        discovery.peripheral.delegate = self
        central.connect(discovery.peripheral, options: nil)
    }

    public func disconnect() {
        pollTimer?.cancel(); pollTimer = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    // MARK: SessionTransport

    public func send(_ frame: [UInt8]) {
        guard let p = peripheral, let w = writeChar else { return }
        // Prefer write-with-response: our frames are small and infrequent, and with-response avoids the
        // canSendWriteWithoutResponse back-pressure dance and silent drops. Fall back only if the
        // characteristic is write-without-response only (some models expose just that).
        let type: CBCharacteristicWriteType = w.properties.contains(.write) ? .withResponse : .withoutResponse
        p.writeValue(Data(frame), for: w, type: type)
    }

    private func startPolling() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.session?.poll() }
        timer.resume()
        pollTimer = timer
    }
}

extension ScooterBLE: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if wantScan { startScan() }
        } else {
            onEvent?(.poweredOff)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let isNavee = services.contains(Self.serviceUUID) || name.lowercased().contains("navee")
        guard isNavee else { return }

        var ad: Advertisement?
        if let mfr = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, mfr.count >= 2 {
            let bytes = [UInt8](mfr)
            let companyID = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
            ad = AdvertisementParser.fromIOSManufacturerData(companyID: companyID, payload: Array(bytes.dropFirst(2)))
        }
        onEvent?(.discovered(Discovery(peripheral: peripheral, name: name, advertisement: ad, rssi: RSSI.intValue)))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        onEvent?(.disconnected(error))
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        pollTimer?.cancel(); pollTimer = nil
        onEvent?(.disconnected(error))
    }
}

extension ScooterBLE: CBPeripheralDelegate {
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard let service = peripheral.services?.first(where: { $0.uuid == Self.serviceUUID }) else { return }
        peripheral.discoverCharacteristics([Self.writeUUID, Self.notifyUUID], for: service)
    }

    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for c in service.characteristics ?? [] {
            if c.uuid == Self.writeUUID { writeChar = c }
            if c.uuid == Self.notifyUUID { peripheral.setNotifyValue(true, for: c) }
        }
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.notifyUUID, writeChar != nil else { return }
        // Notify subscribed and a writer in hand: start the Session handshake.
        let session = Session(transport: self, key: key)
        session.delegate = self
        self.session = session
        session.start()
        startPolling()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.notifyUUID, let data = characteristic.value else { return }
        session?.receive([UInt8](data))
    }
}

extension ScooterBLE: SessionDelegate {
    public func session(_ session: Session, didChangeState state: SessionState) { onEvent?(.stateChanged(state)) }
    public func session(_ session: Session, didUpdate readings: Readings) { onEvent?(.readings(readings)) }
}

// Public passthroughs so the CLI can drive lock/unlock through the live session.
extension ScooterBLE {
    public func setLocked(_ locked: Bool) { queue.async { self.session?.setLocked(locked) } }
    public func apply(_ setting: ScooterSetting, value: Int) { queue.async { self.session?.apply(setting, value: value) } }
}
#endif
