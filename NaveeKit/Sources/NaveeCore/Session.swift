// Transport-agnostic connection logic: the login handshake and the readings loop, with no Bluetooth
// dependency. A transport (CoreBluetooth on iOS/macOS, or the FakeScooter in tests) feeds it inbound bytes
// and sends the frames it emits. This mirrors the state machine in Volt's BleController without any Android.

/// What a Session hands to its transport.
public protocol SessionTransport: AnyObject {
    /// Write one framed packet to the scooter's write characteristic.
    func send(_ frame: [UInt8])
}

public enum SessionState: Equatable {
    case idle
    case authenticating
    case ready            // owner confirmed; readings flowing
    case failed(String)
}

public protocol SessionDelegate: AnyObject {
    func session(_ session: Session, didChangeState state: SessionState)
    func session(_ session: Session, didUpdate readings: Readings)
}

/// Drives one connection. Not thread-safe on its own; call it from a single queue (the BLE delegate queue).
public final class Session {
    public private(set) var state: SessionState = .idle { didSet { delegate?.session(self, didChangeState: state) } }
    public let store = ReadingStore()
    public weak var delegate: SessionDelegate?

    private unowned let transport: SessionTransport
    private let key: OwnerKey
    private let keyIndex: Int
    private var decoder = NaveeProtocol.Decoder()
    private var clock: () -> Int64
    private var authRounds = 0
    private var challengePending = false

    public init(transport: SessionTransport, key: OwnerKey, keyIndex: Int = NaveeProtocol.defaultKeyIndex,
                clock: @escaping () -> Int64 = Session.monotonicMillis) {
        self.transport = transport
        self.key = key
        self.keyIndex = keyIndex
        self.clock = clock
    }

    /// Call once the notify characteristic is subscribed and writes are possible.
    public func start() {
        decoder.reset()
        store.reset()
        authRounds = 0
        challengePending = false
        state = .authenticating
        sendAuth()
    }

    private func sendAuth() {
        authRounds += 1
        guard authRounds <= 3 else { state = .failed("Owner check failed"); return }
        do { transport.send(try NaveeProtocol.auth(identity: key.bytes, keyIndex: keyIndex, role: key.role)) }
        catch { state = .failed("Could not build owner check: \(error)") }
    }

    /// Feed raw bytes received from the notify characteristic.
    public func receive(_ bytes: [UInt8]) {
        for frame in decoder.feed(bytes) { handle(frame) }
    }

    private func handle(_ frame: NaveeProtocol.Frame) {
        let now = clock()
        switch frame.cmd {
        case Command.auth:
            if frame.status != 0 { state = .failed("Scooter rejected this owner key (status \(frame.status))"); return }
            if frame.data.count > 1 {
                // A challenge: answer it, then the scooter sends another 0x30. Set the flag before sending,
                // because a synchronous transport (tests) can deliver the 0x31 reply during send().
                do {
                    let reply = try NaveeProtocol.challengeResponse(to: frame, keyIndex: keyIndex)
                    challengePending = true
                    transport.send(reply)
                } catch { state = .failed("Challenge failed: \(error)") }
            } else if state != .ready {
                // Challenge-free success, or the post-challenge success.
                becomeReady()
            }
        case Command.challengeReply:
            if frame.status != 0 { state = .failed("Challenge rejected (status \(frame.status))"); return }
            if challengePending { challengePending = false; sendAuth() }  // re-send owner check after a good challenge
        default:
            guard state == .ready else { return }
            store.accept(frame, nowMs: now)
            delegate?.session(self, didUpdate: store.readings)
        }
    }

    private func becomeReady() {
        state = .ready
        challengePending = false
        // Volt's after-auth bundle: serial, status, battery, sign states, firmware.
        for cmd in [Command.readSerial, Command.readVehicle, Command.readBattery, Command.readBatteryExtra, Command.readFirmware] {
            if let f = try? NaveeProtocol.read(cmd) { transport.send(f) }
        }
    }

    /// One status + battery poll. Call on a timer (~2 s) while connected.
    public func poll() {
        guard state == .ready else { return }
        for cmd in [Command.readVehicle, Command.readBattery, Command.readBatteryExtra] {
            if let f = try? NaveeProtocol.read(cmd) { transport.send(f) }
        }
    }

    /// Lock or unlock. Only valid once ready.
    public func setLocked(_ locked: Bool) {
        guard state == .ready else { return }
        transport.send(NaveeProtocol.lock(locked))
    }

    /// Apply a writable setting. Returns false (and sends nothing) if not ready or the value is out of range.
    @discardableResult
    public func apply(_ setting: ScooterSetting, value: Int) -> Bool {
        guard state == .ready, let frame = try? setting.frame(value) else { return false }
        transport.send(frame)
        // Refresh settings promptly so the UI reflects the change.
        if let f = try? NaveeProtocol.read(Command.readVehicle) { transport.send(f) }
        return true
    }

    /// A monotonic millisecond clock that needs no Foundation.
    public static func monotonicMillis() -> Int64 {
        #if canImport(Glibc)
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Int64(ts.tv_sec) * 1000 + Int64(ts.tv_nsec) / 1_000_000
        #else
        var ts = timespec()
        clock_gettime(CLOCK_MONOTONIC, &ts)
        return Int64(ts.tv_sec) * 1000 + Int64(ts.tv_nsec) / 1_000_000
        #endif
    }
}

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
