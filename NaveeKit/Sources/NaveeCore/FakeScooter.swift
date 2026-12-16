// A software scooter that speaks the wire protocol: answers the owner check (with an AES challenge, the
// harder path), serves battery/status/serial/firmware reads, and obeys lock/unlock. It lets the whole
// Session login + readings flow be tested end to end with no hardware and no Bluetooth — the same role
// Volt's ScooterSimulation plays. When the real scooters arrive, the CoreBluetooth transport replaces this.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

public final class FakeScooter {
    public private(set) var locked = false
    public private(set) var authenticated = false
    /// The 4-digit PIN the demo scooter currently holds (nil = none), for tests.
    public private(set) var pin: [UInt8]?
    /// True once the owner has been released/unbound (for tests).
    public private(set) var released = false

    /// Evolving demo state, so an app can show live-changing readings with no hardware.
    public struct Demo {
        public var batteryPct = 78
        public var voltageMv = 52_300
        public var currentMa = 1_500        // >0 draw, <0 charging
        public var tempC = 24
        public var charging = false
        public var riding = false
        public var speedKmh = 0.0
        public var tripKm = 0.0
        public var tripSeconds = 0
        public var odometerKm = 1_284.6
        public var maxSpeedKmh = 0.0
        public var rangeKm = 31
    }
    public var demo = Demo()

    /// Advance the simulation by `seconds`. Battery drains while riding, rises while charging; speed drifts.
    public func tick(seconds: Double = 1) {
        if demo.charging {
            demo.currentMa = -2_400
            if demo.batteryPct < 100 { demo.batteryPct = min(100, demo.batteryPct + 1) }
            demo.speedKmh = 0; demo.riding = false
        } else if demo.riding && !locked {
            // Oscillate speed 15–28 km/h, drain battery, accumulate trip.
            let target = 21.0 + 7.0 * sin(Double(demo.tripSeconds) / 6.0)
            demo.speedKmh = max(0, demo.speedKmh + (target - demo.speedKmh) * 0.4)
            demo.currentMa = Int(400 + demo.speedKmh * 120)
            demo.tripSeconds += Int(seconds)
            demo.tripKm += demo.speedKmh * seconds / 3600.0
            demo.odometerKm += demo.speedKmh * seconds / 3600.0
            demo.maxSpeedKmh = max(demo.maxSpeedKmh, demo.speedKmh)
            if demo.tripSeconds % 8 == 0, demo.batteryPct > 0 { demo.batteryPct -= 1 }
            demo.rangeKm = max(0, demo.batteryPct * 45 / 100)
        } else {
            demo.speedKmh = max(0, demo.speedKmh - 6)
            demo.currentMa = 120                 // idle draw
        }
        // Voltage tracks charge (roughly 44–54.6 V across 0–100%).
        demo.voltageMv = 44_000 + demo.batteryPct * 106
        demo.tempC = 23 + (demo.riding ? 6 : 0) + (demo.charging ? 3 : 0)
    }

    /// A ride-push (0x92) notification reflecting current demo motion, for the app to inject for live speed.
    public func rideFrame() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 18)
        d[0] = UInt8(max(0, min(100, demo.batteryPct)))
        le(&d, 2, UInt64(demo.speedKmh * 10), 2)
        d[4] = UInt8(max(0, min(255, demo.rangeKm)))
        le(&d, 5, UInt64(demo.tripKm * 10), 2)
        d[7] = UInt8(max(0, min(255, demo.tripSeconds / 60)))
        le(&d, 8, UInt64(demo.maxSpeedKmh * 10), 2)
        le(&d, 14, UInt64(demo.odometerKm * 10), 4)
        return notify(Command.pushRideV1, [0] + d)
    }

    private let ownerIdentity: [UInt8]
    private let keyIndex: Int
    private var challengePassed = false
    /// Mutable 0x70 settings payload (value byte at each Volt offset). Lets demo-mode controls change state.
    private var settingsBuf: [UInt8] = {
        var d = [UInt8](repeating: 0, count: 48)
        d[1] = 2    // drive mode (ECO)
        d[6] = 1    // range algorithm: actual riding
        d[7] = 1    // metric
        d[31] = 90  // charge limit 90%
        d[34] = 2   // stay on 12 h while locked
        return d
    }()
    /// Models whose 0x70 byte 1 is acceleration (Eco 3 / Turbo 5) rather than the drive mode, like the ST3 Pro
    /// (ModelCatalog.settingsByteIsNotDriveMode). Demo mode sets it for the model it simulates.
    public var accelerationAtByte1 = false {
        didSet { settingsBuf[1] = accelerationAtByte1 ? 3 : 2 }
    }
    private func applySetting(cmd: UInt8, data: [UInt8]) {
        func put(_ off: Int, _ v: UInt8) { if off < settingsBuf.count { settingsBuf[off] = v } }
        switch cmd {
        case 0x52: put(3, data.first ?? 0)
        case 0x53: put(5, data.first ?? 0)
        case 0x55: put(7, data.first ?? 0)
        case 0x56: put(6, data.first ?? 0)
        case 0x5f: put(11, data.first ?? 0)
        case 0x60: put(12, data.first ?? 0)
        case 0x61: put(13, data.first ?? 0)
        case 0x54: put(4, data.first ?? 0)
        case 0x57: put(8, data.first ?? 0)
        case 0x58 where accelerationAtByte1: put(1, data.first ?? 0)    // acceleration (ST3 Pro layout)
        case 0x6c: put(21, data.first ?? 0)                              // prompt sound
        case 0x82: put(39, data.first ?? 0)                              // overspeed control
        case 0x6e where data.count == 2 && data[0] == 2: put(26, data[1])   // dual motor
        case 0x6f where data.count == 2 && data[0] == 7: put(38, data[1])   // long range mode
        case 0x6d where data.count == 2 && data[0] == 1: put(10, data[1])   // ambient light (XT5 layout)
        case 0x6d where data.count == 2 && data[0] == 2: put(23, data[1])   // logo light
        case 0x6d where data.count == 2 && data[0] == 3: put(24, data[1])   // daytime light
        case 0x6a: put(19, data.first ?? 0)
        case 0x5e:
            let v = data.first ?? 0
            put(10, v == 0 ? (settingsBuf[10] & 0x0F) : (0x10 | (v & 0x0F)))
        case 0x6e where data.count == 2 && data[0] == 1: put(25, data[1])   // maximum_speed
        case 0x6f where data.count == 2 && data[0] == 4: put(31, data[1])   // charge_limit
        case 0x6f where data.count == 2 && data[0] == 2: put(34, data[1])   // lock_expiry
        case 0x6f where data.count == 2 && data[0] == 1: put(33, data[1])   // timed_charging
        case 0x6f where data.count == 2 && data[0] == 5: put(32, data[1])   // low battery mode
        case 0x81 where data.count == 2 && (1...3).contains(data[0]):       // hill assist bits
            let bit = UInt8(1) << (data[0] - 1)
            put(37, data[1] != 0 ? (settingsBuf[37] | bit) : (settingsBuf[37] & ~bit))
        case 0x6d where data.count == 3 && (data[0] == 4 || data[0] == 5):  // strip / star light
            let (setting, color) = data[0] == 4 ? (10, 16) : (17, 18)
            switch data[1] {
            case 0: put(setting, data[2] != 0 ? (settingsBuf[setting] | 0x80) : (settingsBuf[setting] & 0x7F))
            case 1: put(setting, (settingsBuf[setting] & 0x80) | (data[2] & 0x7F))
            case 2: put(color, (settingsBuf[color] & 0xF0) | (data[2] & 0x0F))
            case 3: put(color, (settingsBuf[color] & 0x0F) | ((data[2] & 0x0F) << 4))
            default: break
            }
        case 0x6f where data.count == 5 && data[0] == 3:                    // charge start, local seconds
            for i in 0..<4 { put(27 + i, data[1 + i]) }
        default: break
        }
    }

    /// `ownerIdentity` is the six bytes this scooter will accept as its owner. `useChallenge` picks the
    /// AES challenge path (as the UT5 MAX does) rather than the challenge-free N65i style.
    public let useChallenge: Bool

    public init(ownerIdentity: [UInt8], keyIndex: Int = NaveeProtocol.defaultKeyIndex, useChallenge: Bool = true) {
        precondition(ownerIdentity.count == 6)
        self.ownerIdentity = ownerIdentity
        self.keyIndex = keyIndex
        self.useChallenge = useChallenge
    }

    /// Feed bytes the phone wrote; get back the bytes the scooter would notify.
    public func write(_ bytes: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        for (cmd, payload) in parseInbound(bytes) { out += respond(cmd: cmd, data: payload) }
        return out
    }

    /// Parses phone→scooter frames. Unlike notifications, these come in two shapes: a read is
    /// `55 AA flag cmd checksum FE FD` (no length byte); a write is `55 AA flag cmd len payload… checksum FE FD`.
    /// The scooter tells them apart by the command, so this returns (cmd, payload) with payload empty for reads.
    private func parseInbound(_ bytes: [UInt8]) -> [(UInt8, [UInt8])] {
        var frames: [(UInt8, [UInt8])] = []
        var i = 0
        while i + 7 <= bytes.count {
            guard bytes[i] == 0x55, bytes[i + 1] == 0xAA else { i += 1; continue }
            let cmd = bytes[i + 3]
            if Command.reads.contains(cmd) {
                // 7-byte read: 55 aa flag cmd checksum fe fd
                if bytes[i + 5] == 0xFE, bytes[i + 6] == 0xFD { frames.append((cmd, [])); i += 7; continue }
            }
            // write: length byte at i+4
            let len = Int(bytes[i + 4])
            let total = len + 8
            if i + total <= bytes.count, bytes[i + total - 2] == 0xFE, bytes[i + total - 1] == 0xFD {
                frames.append((cmd, Array(bytes[(i + 5)..<(i + 5 + len)])))
                i += total
            } else { i += 1 }
        }
        return frames
    }

    private func respond(cmd: UInt8, data: [UInt8]) -> [UInt8] {
        switch cmd {
        case Command.auth:
            let payload = data                  // {selector, role, id0..5, trailer}
            guard payload.count == 9, Array(payload[2..<8]) == ownerIdentity else {
                return notify(Command.auth, [1])  // reject: not our owner
            }
            if useChallenge && !challengePassed {
                // status 0 + 16-byte challenge (legacy form). The scooter re-sends the owner check after a
                // good 0x31, so only the FIRST owner check challenges; the second authenticates.
                let challenge: [UInt8] = (0..<16).map { UInt8($0) }
                return notify(Command.auth, [0] + challenge)
            }
            authenticated = true
            return notify(Command.auth, [0])    // challenge-free success, or 2nd owner check after challenge

        case Command.challengeReply:
            // Verify the phone's AES response. A phone→scooter frame carries no status byte, so the whole
            // payload is the 16-byte response.
            let challenge: [UInt8] = (0..<16).map { UInt8($0) }
            let expected = AES128.encryptECB(challenge, key: NaveeProtocol.keys[keyIndex])
            let ok = data == expected
            challengePassed = ok
            return notify(Command.challengeReply, ok ? [0] : [1])

        case Command.lock where authenticated:
            locked = data.first == 1
            return notify(Command.lock, [0])

        case 0x63 where authenticated:
            // Password lock: [1,1,d,d,d,d] sets a PIN; [0,...] turns it off. Just record and acknowledge.
            if data.count == 6, data[0] == 1, data[1] == 1 { pin = Array(data[2..<6]) } else { pin = nil }
            return notify(0x63, [0])

        case Command.readPin where authenticated:
            // [enabled][4 digits]; 0xFF digits when none has been set.
            if let pin { return notify(Command.readPin, [0, 1] + pin) }
            return notify(Command.readPin, [0, 0, 0xFF, 0xFF, 0xFF, 0xFF])

        case 0x50 where authenticated:
            // Release / unbind: the scooter clears its owner. Acknowledge, then it would accept a new key.
            released = true; pin = nil
            return notify(0x50, [0])

        case Command.readSerial where authenticated:
            return notify(Command.readSerial, [0] + Array("A1B2C3D4E5F6G7H8".utf8))
        case Command.readBattery where authenticated:
            return notify(Command.readBattery, [0] + sampleBattery())
        case Command.readVehicle where authenticated:
            return notify(Command.readVehicle, [0] + sampleSettings())
        case Command.readBatteryExtra where authenticated:
            let currentSign: UInt8 = demo.currentMa < 0 ? 1 : 0   // negative = charging
            return notify(Command.readBatteryExtra, [0, 0, currentSign])
        case Command.readFirmware where authenticated:
            return notify(Command.readFirmware, [0] + Array("1234".utf8) + Array("0011".utf8) + Array("0205".utf8))
        case let c where authenticated && NaveeProtocol.settingCommands.contains(c):
            applySetting(cmd: c, data: data)
            return notify(c, [0])
        default:
            return authenticated ? notify(cmd, [0]) : []
        }
    }

    private func sampleBattery() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 24)
        d[1] = UInt8(max(0, min(100, demo.batteryPct)))
        le(&d, 2, UInt64(demo.voltageMv), 4)
        le(&d, 6, UInt64(abs(demo.currentMa)), 4)   // magnitude; sign state below
        d[10] = 97                                  // health 97%
        d[11] = UInt8(max(0, min(60, demo.tempC)))
        d[12] = demo.charging ? 1 : 0               // charging state
        return d
    }

    private func sampleSettings() -> [UInt8] {
        var d = settingsBuf
        d[2] = locked ? 1 : 0                      // lock reflects the lock/unlock command
        return d
    }

    private func le(_ d: inout [UInt8], _ off: Int, _ value: UInt64, _ len: Int) {
        for i in 0..<len { d[off + i] = UInt8((value >> (8 * i)) & 0xFF) }
    }

    private func notify(_ cmd: UInt8, _ dataWithStatus: [UInt8]) -> [UInt8] {
        NaveeProtocol.encode(cmd: cmd, data: dataWithStatus, lengthPresent: true, flag: 0)
    }
}

/// Connects a Session to a FakeScooter without any Bluetooth, modelling real BLE's asynchrony: send()
/// only queues, and `pump()` delivers queued writes to the scooter and feeds its replies back (which may
/// queue more). This avoids the synchronous re-entrancy a naive loopback would cause, and gives the iOS
/// app a way to drive its UI against a simulated scooter in tests and SwiftUI previews.
public final class LoopbackTransport: SessionTransport {
    public let scooter: FakeScooter
    public weak var session: Session?
    private var outbox: [[UInt8]] = []

    public init(scooter: FakeScooter) { self.scooter = scooter }

    public func send(_ frame: [UInt8]) { outbox.append(frame) }

    /// Deliver all queued writes and their replies until nothing is left to do.
    public func pump() {
        while !outbox.isEmpty {
            let frame = outbox.removeFirst()
            let reply = scooter.write(frame)
            if !reply.isEmpty { session?.receive(reply) }
        }
    }
}
