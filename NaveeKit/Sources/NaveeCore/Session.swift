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
    /// A change sent with `change(_:to:)` finished: confirmed by readback, sent with nothing to read back, or failed.
    func session(_ session: Session, didFinish change: ChangeOutcome)
    /// The handlebar PIN the owner asked to see (`revealPin()`), or nil if the scooter has none / refused.
    /// Show it briefly; never store or log it.
    func session(_ session: Session, didRevealPin digits: [Int]?)
}

public extension SessionDelegate {
    func session(_ session: Session, didFinish change: ChangeOutcome) {}
    func session(_ session: Session, didRevealPin digits: [Int]?) {}
}

/// Why a change wasn't sent. Mirrors Volt's CapabilityResolver reasons for the preconditions we check.
public enum ChangeRefusal: Error, Equatable, CustomStringConvertible {
    case notReady, busy, notOffered, outOfRange, serialUnchecked, staleStatus, noMotionReport, moving, locked, firmwareUnknown, pinOff

    public var description: String {
        switch self {
        case .notReady: return "Not connected to the scooter"
        case .busy: return "Waiting for the last change to be confirmed"
        case .notOffered: return "This model doesn't offer that control"
        case .outOfRange: return "That value isn't one the official app offers"
        case .serialUnchecked: return "Still checking which scooter this is"
        case .staleStatus: return "Waiting for a fresh status from the scooter"
        case .noMotionReport: return "Waiting for the scooter to report its speed"
        case .moving: return "Stop the scooter first"
        case .locked: return "Unlock the scooter first"
        case .firmwareUnknown: return "Waiting for the scooter's firmware versions"
        case .pinOff: return "Set a handlebar PIN first (Find My, PIN & proximity → Handlebar PIN)"
        }
    }
}

public enum ChangeOutcome: Equatable {
    /// The scooter reported the new value back.
    case confirmed(key: String, value: Int)
    /// The scooter acknowledged it, but there's no reading to confirm it with.
    case acknowledged(key: String, value: Int)
    /// Refused by the scooter, or no confirmation within `Session.confirmTimeoutMs`.
    case failed(key: String, value: Int, reason: String)
}

/// Drives one connection. Not thread-safe on its own; call it from a single queue (the BLE delegate queue).
public final class Session {
    /// A status reply older than this no longer admits a change (Volt: STATUS_MAX_AGE_MS).
    public static let statusMaxAgeMs: Int64 = 7_000
    /// A motion report older than this no longer proves the scooter is stopped (Volt: BleController.stationary).
    public static let motionMaxAgeMs: Int64 = 6_000
    /// How long a change waits for its readback before it's reported as failed.
    public static let confirmTimeoutMs: Int64 = 4_000
    /// Status polling interval. Polls follow the scooter's replies as well as a timer, because iOS suspends
    /// timers in the background and wakes the app only when the scooter sends something.
    public static let defaultPollIntervalMs: Int64 = 2_000
    /// This connection's polling interval: 2 s by default; the app slows it while nobody is looking and the
    /// scooter is parked, to save both batteries.
    public var pollIntervalMs: Int64 = Session.defaultPollIntervalMs

    public private(set) var state: SessionState = .idle { didSet { delegate?.session(self, didChangeState: state) } }
    public let store = ReadingStore()
    public weak var delegate: SessionDelegate?
    /// The advertised model ID, which picks the control rules. 0 = unknown (Lock only).
    public var modelID: Int { didSet { configureStore() } }
    /// The serial this connection must have (a saved scooter's). nil = a new scooter; any serial is accepted.
    public let expectedSerial: String?
    /// True once the scooter's serial has been read (and matched `expectedSerial`, if one was given).
    public private(set) var serialChecked = false

    private unowned let transport: SessionTransport
    private let key: OwnerKey
    private let keyIndex: Int
    private var decoder = NaveeProtocol.Decoder()
    private var clock: () -> Int64
    private var authRounds = 0
    private var challengePending = false
    private var lastStatusMs: Int64?
    private var lastMotionMs: Int64?
    private var lastPollMs: Int64?
    private struct Pending { let key: String; let value: Int; let readback: String?; let cmd: UInt8; let deadline: Int64; var acked: Bool }
    private var pending: Pending?
    /// The owner asked to see the PIN: the next 0x7A reply's digits go to `didRevealPin`, once.
    private var revealRequested = false

    /// `clock` must count time while the device sleeps (CLOCK_MONOTONIC on Darwin and Linux does), so a status
    /// from before a sleep is never mistaken for a fresh one.
    public init(transport: SessionTransport, key: OwnerKey, keyIndex: Int = NaveeProtocol.defaultKeyIndex,
                modelID: Int = 0, expectedSerial: String? = nil,
                clock: @escaping () -> Int64 = Session.monotonicMillis) {
        self.transport = transport
        self.key = key
        self.keyIndex = keyIndex
        self.modelID = modelID
        self.expectedSerial = expectedSerial.map(Session.normalizedSerial)
        self.clock = clock
        configureStore()
    }

    private func configureStore() {
        store.settingsByteIsAcceleration = ModelCatalog.settingsByteIsNotDriveMode(modelID)
    }

    /// Call once the notify characteristic is subscribed and writes are possible.
    public func start() {
        decoder.reset()
        store.reset()
        authRounds = 0
        challengePending = false
        serialChecked = false
        lastStatusMs = nil; lastMotionMs = nil; lastPollMs = nil
        pending = nil
        revealRequested = false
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
        for frame in decoder.feed(bytes) {
            handle(frame)
            if case .failed = state { return }
        }
        guard state == .ready else { return }
        checkPendingTimeout(clock())
        pollIfDue()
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
            if let p = pending, frame.cmd == p.cmd {
                acknowledge(frame, p)
                return
            }
            store.accept(frame, nowMs: now)
            if frame.cmd == Command.readPin, revealRequested {
                revealRequested = false
                let digits = frame.status == 0 ? PinState(payload: frame.payload)?.digits : nil
                delegate?.session(self, didRevealPin: digits)
            }
            if frame.status == 0 {
                if frame.cmd == Command.readVehicle { lastStatusMs = now }
                if frame.cmd == Command.pushRideV0 || frame.cmd == Command.pushRideV1 { lastMotionMs = now }
                if frame.cmd == Command.readSerial { checkSerial() }
            }
            if case .failed = state { return }
            delegate?.session(self, didUpdate: store.readings)
            checkPendingReadback()
        }
    }

    private func checkSerial() {
        guard let serial = store.readings.serial.map(Session.normalizedSerial), !serial.isEmpty else { return }
        if let expected = expectedSerial, expected != serial {
            pending = nil
            state = .failed("This isn't the saved scooter (its serial doesn't match). Nothing was changed.")
            return
        }
        serialChecked = true
    }

    private func becomeReady() {
        state = .ready
        challengePending = false
        lastPollMs = clock()
        // Volt's after-auth bundle: serial, status, battery, sign states, firmware. Then the PIN state (0x7A),
        // once, so the app knows whether a handlebar PIN is on; it's never polled.
        for cmd in [Command.readSerial, Command.readVehicle, Command.readBattery, Command.readBatteryExtra, Command.readFirmware,
                    Command.readPin] {
            if let f = try? NaveeProtocol.read(cmd) { transport.send(f) }
        }
    }

    /// One status + battery poll. Call on a timer (~2 s) while connected; replies also trigger it when due.
    public func poll() {
        guard state == .ready else { return }
        let now = clock()
        lastPollMs = now
        checkPendingTimeout(now)
        for cmd in [Command.readVehicle, Command.readBattery, Command.readBatteryExtra] {
            if let f = try? NaveeProtocol.read(cmd) { transport.send(f) }
        }
    }

    private func pollIfDue() {
        guard let last = lastPollMs else { return }
        if clock() - last >= pollIntervalMs { poll() }
    }

    // MARK: Changes

    /// Whether `setting` may be set to `value` right now; nil = it may. The UI can use this to explain a
    /// disabled control.
    public func refusal(_ setting: ScooterSetting, _ value: Int) -> ChangeRefusal? {
        guard state == .ready else { return .notReady }
        guard pending == nil else { return .busy }
        guard let rule = setting.rule(for: modelID) else { return .notOffered }
        guard setting.allows(value, modelID: modelID) else { return .outOfRange }
        guard serialChecked else { return .serialUnchecked }
        return gateRefusal(rule.gate)
    }

    /// Whether the connection's state currently satisfies `gate` (fresh status, stopped, unlocked, firmware
    /// read). nil = it does. Shared by control changes and the PIN workflow.
    private func gateRefusal(_ gate: Gate) -> ChangeRefusal? {
        guard state == .ready else { return .notReady }
        guard serialChecked else { return .serialUnchecked }
        let now = clock()
        let r = store.readings
        if gate.contains(.freshStatus) {
            guard let t = lastStatusMs, now - t <= Session.statusMaxAgeMs else { return .staleStatus }
        }
        if gate.contains(.stationary) {
            guard let t = lastMotionMs, now - t <= Session.motionMaxAgeMs else {
                return lastMotionMs == nil ? .noMotionReport : .staleStatus
            }
            guard let speed = r.speedKmh, speed == 0 else { return .moving }
        }
        if gate.contains(.unlocked), r.locked != false { return .locked }
        if gate.contains(.firmwareRead), r.meterVersion == nil && r.controllerVersion == nil { return .firmwareUnknown }
        if gate.contains(.pinEnabled), r.pinEnabled != true { return .pinOff }
        return nil
    }

    /// Send one change, if every precondition holds; then confirm it by reading the setting back. Returns the
    /// refusal, or nil once the change is sent. The result arrives later via `didFinish`.
    @discardableResult
    public func change(_ setting: ScooterSetting, to value: Int) -> ChangeRefusal? {
        if let why = refusal(setting, value) { return why }
        guard let frame = try? setting.frame(value, modelID: modelID) else { return .outOfRange }
        pending = Pending(key: setting.key, value: value, readback: setting.readback, cmd: frame[3],
                          deadline: clock() + Session.confirmTimeoutMs, acked: false)
        transport.send(frame)
        if let f = try? NaveeProtocol.read(Command.readVehicle) { transport.send(f) }
        return nil
    }

    // MARK: Handlebar PIN
    //
    // The PIN command (0x63) is NOT reachable through the generic control path (it's off the settings
    // allowlist). It's only ever sent through these two methods, which validate the digits, go through the
    // same gate as a change (ready, fresh status, stopped), and never read the PIN back — the scooter doesn't
    // echo it, and we don't want it. "Confirmed" is the scooter's acknowledgement of the write.

    /// Set the 4-digit handlebar PIN. `digits` must be exactly four values 0...9. The result arrives via
    /// `didFinish` as `.acknowledged(key: "pin")` on success.
    @discardableResult
    public func setPin(_ digits: [Int]) -> ChangeRefusal? {
        guard SettingsCatalog.offersPin(modelID) else { return .notOffered }
        guard pending == nil else { return .busy }
        guard digits.count == 4, digits.allSatisfy({ (0...9).contains($0) }) else { return .outOfRange }
        if let why = gateRefusal([.freshStatus, .stationary]) { return why }
        guard let frame = try? NaveeProtocol.setPin(digits.map { UInt8($0) }) else { return .outOfRange }
        pending = Pending(key: "pin", value: 0, readback: nil, cmd: frame[3],
                          deadline: clock() + Session.confirmTimeoutMs, acked: false)
        transport.send(frame)
        return nil
    }

    /// Turn the handlebar PIN lock off. Result via `didFinish` as `.acknowledged(key: "pin_off")`.
    @discardableResult
    public func clearPin() -> ChangeRefusal? {
        guard SettingsCatalog.offersPin(modelID) else { return .notOffered }
        guard pending == nil else { return .busy }
        if let why = gateRefusal([.freshStatus, .stationary]) { return why }
        let frame = NaveeProtocol.clearPin()
        pending = Pending(key: "pin_off", value: 0, readback: nil, cmd: frame[3],
                          deadline: clock() + Session.confirmTimeoutMs, acked: false)
        transport.send(frame)
        return nil
    }

    /// Read the handlebar PIN so the owner can see it (the official app shows it too). The digits arrive once via
    /// `didRevealPin` and are not kept by the session or the readings.
    @discardableResult
    public func revealPin() -> ChangeRefusal? {
        guard SettingsCatalog.offersPin(modelID) else { return .notOffered }
        guard state == .ready else { return .notReady }
        guard serialChecked else { return .serialUnchecked }
        revealRequested = true
        if let f = try? NaveeProtocol.read(Command.readPin) { transport.send(f) }
        return nil
    }

    // MARK: Scheduled charging start
    //
    // Sets the scooter's clock to the phone's, then the start time, in local seconds. Only where the model offers
    // scheduled charging (the `timed_charging` control), through that control's gate, confirmed by reading the
    // start back. Turning the schedule on or off is the ordinary `timed_charging` change.

    /// Whether a scheduled start can be any minute (the UT5 MAX, as Volt verified) or only a whole local hour.
    public static func chargeStartAnyMinute(_ modelID: Int) -> Bool { modelID == ScooterSetting.UT5 }

    /// Set when a scheduled charge starts. Result via `didFinish` as `.confirmed(key: "charge_start", …)`.
    @discardableResult
    public func setChargeStart(unixSeconds: Int64, tzOffsetSeconds: Int, nowUnixSeconds: Int64) -> ChangeRefusal? {
        guard let schedule = SettingsCatalog.setting("timed_charging"), let rule = schedule.rules[modelID] else { return .notOffered }
        guard pending == nil else { return .busy }
        if let why = gateRefusal(rule.gate) { return why }
        guard unixSeconds > nowUnixSeconds, unixSeconds - nowUnixSeconds <= 48 * 3600 else { return .outOfRange }
        // Off the UT5 MAX the official app only offers whole local hours (Volt's chargeStartAllowed).
        if !Session.chargeStartAnyMinute(modelID), (unixSeconds + Int64(tzOffsetSeconds)) % 3600 != 0 { return .outOfRange }
        guard let clockFrame = try? NaveeProtocol.localTime(selector: NaveeProtocol.clockSelector, unixSeconds: nowUnixSeconds,
                                                            tzOffsetSeconds: tzOffsetSeconds),
              let startFrame = try? NaveeProtocol.localTime(selector: NaveeProtocol.chargeStartSelector, unixSeconds: unixSeconds,
                                                            tzOffsetSeconds: tzOffsetSeconds) else { return .outOfRange }
        pending = Pending(key: "charge_start", value: Int(unixSeconds) + tzOffsetSeconds, readback: "chargeStartLocal",
                          cmd: startFrame[3], deadline: clock() + Session.confirmTimeoutMs, acked: false)
        transport.send(clockFrame)
        transport.send(startFrame)
        if let f = try? NaveeProtocol.read(Command.readVehicle) { transport.send(f) }
        return nil
    }

    // MARK: Release / unbind
    //
    // Clears the scooter's stored owner so another app (or a new key) can claim it — the only way to hand a
    // Cruisr-bound scooter back to the official app. Off the generic path, gated, confirmed by acknowledgement.
    // After this succeeds the scooter is unowned and will adopt the next key offered, so the caller should stop
    // advertising ownership (forget the saved scooter) and let the person re-bind deliberately.

    /// Release / unbind the scooter. Result via `didFinish` as `.acknowledged(key: "release")`.
    @discardableResult
    public func release() -> ChangeRefusal? {
        guard pending == nil else { return .busy }
        if let why = gateRefusal([.freshStatus, .stationary]) { return why }
        let frame = NaveeProtocol.release()
        pending = Pending(key: "release", value: 0, readback: nil, cmd: frame[3],
                          deadline: clock() + Session.confirmTimeoutMs, acked: false)
        transport.send(frame)
        return nil
    }

    /// Lock or unlock, through the same gate as every other change.
    @discardableResult
    public func setLocked(_ locked: Bool) -> ChangeRefusal? {
        guard let lock = SettingsCatalog.setting("lock") else { return .notOffered }
        return change(lock, to: locked ? 1 : 0)
    }

    /// Compatibility wrapper: true if the change was sent.
    @discardableResult
    public func apply(_ setting: ScooterSetting, value: Int) -> Bool { change(setting, to: value) == nil }

    private func acknowledge(_ frame: NaveeProtocol.Frame, _ p: Pending) {
        if frame.status != 0 {
            finish(.failed(key: p.key, value: p.value, reason: "The scooter refused it (status \(frame.status))"))
            return
        }
        pending?.acked = true
        // No readback for this control, or this scooter has never reported that field (e.g. the drive-mode cap on
        // an ST3 Pro, whose status reply is too short): the acknowledgement is all we'll get.
        if p.readback == nil || store.readings.value(forReadback: p.readback) == nil {
            finish(.acknowledged(key: p.key, value: p.value))
        }
        else { checkPendingReadback() }
    }

    private func checkPendingReadback() {
        guard let p = pending, let field = p.readback,
              store.readings.value(forReadback: field) == p.value else { return }
        finish(.confirmed(key: p.key, value: p.value))
    }

    private func checkPendingTimeout(_ now: Int64) {
        guard let p = pending, now > p.deadline else { return }
        finish(.failed(key: p.key, value: p.value,
                       reason: p.acked ? "The scooter didn't report the new value" : "No reply from the scooter"))
    }

    private func finish(_ outcome: ChangeOutcome) {
        pending = nil
        delegate?.session(self, didFinish: outcome)
        // A PIN change: refresh the PIN state (on/off) so the app shows the right buttons.
        switch outcome {
        case .acknowledged(let key, _) where key == "pin" || key == "pin_off":
            if let f = try? NaveeProtocol.read(Command.readPin) { transport.send(f) }
        default: break
        }
    }

    /// Serials compare without case or surrounding whitespace/NULs.
    public static func normalizedSerial(_ s: String) -> String {
        let junk: Set<Character> = [" ", "\u{0}", "\n", "\r", "\t"]
        var chars = Substring(s)
        while let c = chars.first, junk.contains(c) { chars = chars.dropFirst() }
        while let c = chars.last, junk.contains(c) { chars = chars.dropLast() }
        return chars.uppercased()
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
