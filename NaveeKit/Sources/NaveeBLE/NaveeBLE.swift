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
        /// Found already connected to this phone (by iOS or another app, e.g. the NAVEE app), not advertising.
        public var alreadyConnected = false
        public var id: UUID { peripheral.identifier }
        /// 12 hex digits from the advertisement, when it carries the address. Keep it out of logs.
        public var address: String? { advertisement?.addressHex }
        public var modelName: String {
            advertisement.map { ModelCatalog.name(for: $0.productID) } ?? (name.isEmpty ? "NAVEE scooter" : name)
        }
    }

    public enum Event {
        case poweredOff
        case discovered(Discovery)
        case stateChanged(SessionState)
        case readings(Readings)
        /// A change wasn't sent, and why.
        case changeRefused(ChangeRefusal)
        /// A sent change finished (confirmed by readback, acknowledged, or failed).
        case changeFinished(ChangeOutcome)
        /// The handlebar PIN the owner asked to see, or nil. Show briefly; never store or log.
        case pinRevealed([Int]?)
        case disconnected(Error?)
        /// The link dropped and a reconnect is pending (it completes whenever the scooter is back in range).
        case reconnecting
    }

    public var onEvent: ((Event) -> Void)?
    /// Every chunk written to or notified by the scooter (outgoing = true for writes), on the BLE queue. Only the
    /// guided model check listens, and it redacts secrets before keeping anything (NaveeCore.ModelCheck).
    public var onRawBytes: ((_ outgoing: Bool, _ bytes: [UInt8]) -> Void)?

    /// This phone's owner key, if it has one (someone using only shared scooters may not).
    private let defaultKey: OwnerKey?
    /// The key for the connection in progress: a shared scooter's own key, or the default.
    private var connectKey: OwnerKey?
    private let queue = DispatchQueue(label: "navee.ble")
    private var central: CBCentralManager!
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var session: Session?
    private var pollTimer: DispatchSourceTimer?
    private var wantScan = false
    private var modelID = 0
    private var expectedSerial: String?
    /// Keep reconnecting after a drop (a pending CoreBluetooth connect never times out).
    private var stayConnected = false
    /// A saved scooter to connect to once Bluetooth is on.
    private var pendingTarget: UUID?

    public init(key: OwnerKey?) {
        self.defaultKey = key
        super.init()
        central = CBCentralManager(delegate: self, queue: queue)
    }

    /// Begin scanning for NAVEE scooters. Discovered peripherals arrive via `.discovered`. If Bluetooth isn't
    /// powered on yet, the scan starts as soon as it is. Scooters don't advertise their service, so this is a
    /// foreground scan with no service filter.
    public func startScan() {
        wantScan = true
        guard central.state == .poweredOn else { return }
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        // A scooter that's already connected to this phone (often by the NAVEE app) stops advertising, so a scan
        // never sees it. iOS can still hand it to us by service.
        for p in central.retrieveConnectedPeripherals(withServices: [Self.serviceUUID]) {
            var d = Discovery(peripheral: p, name: p.name ?? "", advertisement: nil, rssi: 0)
            d.alreadyConnected = true
            onEvent?(.discovered(d))
        }
    }

    public func stopScan() {
        wantScan = false
        central.stopScan()
    }

    /// Connect to a scooter from a scan and run the owner check. Pass the saved scooter's serial when it is
    /// one: after the owner check the session stops unless the serial matches. Only call this for a saved
    /// scooter (KeyOfferPolicy) or one the person picked and confirmed: an unowned scooter adopts the key.
    /// `key` overrides this phone's owner key for this connection (a scooter someone shared).
    public func connect(_ discovery: Discovery, modelID: Int? = nil, expectedSerial: String?, key: OwnerKey? = nil,
                        stayConnected: Bool = true) {
        stopScan()
        connectKey = key ?? defaultKey
        self.modelID = modelID ?? discovery.advertisement?.productID ?? 0
        self.expectedSerial = expectedSerial
        self.stayConnected = stayConnected
        open(discovery.peripheral)
    }

    /// Reconnect to a saved scooter by its CoreBluetooth identifier, with no scan (the scooter doesn't advertise
    /// its service, so a background scan can't find it). The connect stays pending until it's in range.
    public func connect(savedPeripheralID id: UUID, modelID: Int, expectedSerial: String, key: OwnerKey? = nil,
                        stayConnected: Bool = true) {
        connectKey = key ?? defaultKey
        self.modelID = modelID
        self.expectedSerial = expectedSerial
        self.stayConnected = stayConnected
        queue.async {
            guard self.central.state == .poweredOn else { self.pendingTarget = id; return }
            self.connectNow(id)
        }
    }

    private func connectNow(_ id: UUID) {
        pendingTarget = nil
        guard let p = central.retrievePeripherals(withIdentifiers: [id]).first else {
            onEvent?(.disconnected(nil))
            return
        }
        open(p)
    }

    private func open(_ p: CBPeripheral) {
        peripheral = p
        p.delegate = self
        central.connect(p, options: nil)
    }

    public func disconnect() {
        stayConnected = false
        pendingTarget = nil
        pollTimer?.cancel(); pollTimer = nil
        if let p = peripheral { central.cancelPeripheralConnection(p) }
    }

    /// The connected scooter's CoreBluetooth identifier (what a saved scooter keeps).
    public var peripheralID: UUID? { peripheral?.identifier }

    // MARK: SessionTransport

    public func send(_ frame: [UInt8]) {
        guard let p = peripheral, let w = writeChar else { return }
        // Prefer write-with-response: our frames are small and infrequent, and with-response avoids the
        // canSendWriteWithoutResponse back-pressure dance and silent drops. Fall back only if the
        // characteristic is write-without-response only (some models expose just that).
        let type: CBCharacteristicWriteType = w.properties.contains(.write) ? .withResponse : .withoutResponse
        onRawBytes?(true, frame)
        p.writeValue(Data(frame), for: w, type: type)
    }

    private func startPolling() {
        pollTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 2, repeating: 2)
        timer.setEventHandler { [weak self] in self?.session?.poll() }
        timer.resume()
        pollTimer = timer
    }

    private func linkLost() {
        pollTimer?.cancel(); pollTimer = nil
        writeChar = nil
        session = nil
    }
}

extension ScooterBLE: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if wantScan { startScan() }
            if let id = pendingTarget { connectNow(id) }
        } else {
            onEvent?(.poweredOff)
        }
    }

    public func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                               advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let ad = (advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data)
            .flatMap { AdvertisementParser.fromManufacturerData([UInt8]($0)) }
        guard AdvertisementParser.isScooter(name: name, advertisesService: services.contains(Self.serviceUUID),
                                            advertisement: ad) else { return }
        onEvent?(.discovered(Discovery(peripheral: peripheral, name: name, advertisement: ad, rssi: RSSI.intValue)))
    }

    public func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([Self.serviceUUID])
    }

    public func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }   // one we already gave up on
        linkLost()
        if stayConnected { central.connect(peripheral, options: nil); onEvent?(.reconnecting) }
        else { onEvent?(.disconnected(error)) }
    }

    public func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard peripheral == self.peripheral else { return }   // one we already gave up on
        linkLost()
        // A dropped link is reopened with a pending connect, which never times out (Volt's iOS port does the
        // same), so the scooter reconnects by itself when it's back in range.
        if stayConnected { central.connect(peripheral, options: nil); onEvent?(.reconnecting) }
        else { onEvent?(.disconnected(error)) }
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
        guard let key = connectKey ?? defaultKey else { disconnect(); onEvent?(.disconnected(nil)); return }
        let session = Session(transport: self, key: key, modelID: modelID, expectedSerial: expectedSerial)
        session.delegate = self
        self.session = session
        session.start()
        startPolling()
    }

    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == Self.notifyUUID, let data = characteristic.value else { return }
        onRawBytes?(false, [UInt8](data))
        session?.receive([UInt8](data))
    }
}

extension ScooterBLE: SessionDelegate {
    public func session(_ session: Session, didChangeState state: SessionState) {
        onEvent?(.stateChanged(state))
        // A rejected key or a serial that isn't the saved scooter's: hang up and don't retry.
        if case .failed = state {
            stayConnected = false
            pollTimer?.cancel(); pollTimer = nil
            if let p = peripheral { central.cancelPeripheralConnection(p) }
        }
    }
    public func session(_ session: Session, didUpdate readings: Readings) { onEvent?(.readings(readings)) }
    public func session(_ session: Session, didFinish change: ChangeOutcome) { onEvent?(.changeFinished(change)) }
    public func session(_ session: Session, didRevealPin digits: [Int]?) { onEvent?(.pinRevealed(digits)) }
}

// Public passthroughs so the CLI can drive lock/unlock through the live session.
extension ScooterBLE {
    /// Lock or unlock through the session's gate. A refusal arrives as `.changeRefused`.
    public func setLocked(_ locked: Bool) {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.setLocked(locked) { self.onEvent?(.changeRefused(why)) }
        }
    }

    /// Change a setting through the session's gate. A refusal arrives as `.changeRefused`.
    public func apply(_ setting: ScooterSetting, value: Int) {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.change(setting, to: value) { self.onEvent?(.changeRefused(why)) }
        }
    }

    /// Set the 4-digit handlebar PIN through the gate. A refusal arrives as `.changeRefused`.
    public func setPin(_ digits: [Int]) {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.setPin(digits) { self.onEvent?(.changeRefused(why)) }
        }
    }

    /// Set the scheduled charge start (clock first, then the start) through the gate.
    public func setChargeStart(unixSeconds: Int64, tzOffsetSeconds: Int) {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            let now = Int64(Date().timeIntervalSince1970)
            if let why = s.setChargeStart(unixSeconds: unixSeconds, tzOffsetSeconds: tzOffsetSeconds, nowUnixSeconds: now) {
                self.onEvent?(.changeRefused(why))
            }
        }
    }

    /// Turn the handlebar PIN off through the gate.
    public func clearPin() {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.clearPin() { self.onEvent?(.changeRefused(why)) }
        }
    }

    /// Read the handlebar PIN for the owner to see. The digits arrive as `.pinRevealed`.
    public func revealPin() {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.revealPin() { self.onEvent?(.changeRefused(why)) }
        }
    }

    /// Release / unbind the scooter through the gate.
    public func release() {
        queue.async {
            guard let s = self.session else { self.onEvent?(.changeRefused(.notReady)); return }
            if let why = s.release() { self.onEvent?(.changeRefused(why)) }
        }
    }
}
#endif
