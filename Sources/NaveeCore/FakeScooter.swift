// A software scooter that speaks the wire protocol: answers the owner check (with an AES challenge, the
// harder path), serves battery/status/serial/firmware reads, and obeys lock/unlock. It lets the whole
// Session login + readings flow be tested end to end with no hardware and no Bluetooth — the same role
// Volt's ScooterSimulation plays. When the real scooters arrive, the CoreBluetooth transport replaces this.

public final class FakeScooter {
    public private(set) var locked = false
    public private(set) var authenticated = false
    private let ownerIdentity: [UInt8]
    private let keyIndex: Int
    private var challengePassed = false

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

        case Command.readSerial where authenticated:
            return notify(Command.readSerial, [0] + Array("A1B2C3D4E5F6G7H8".utf8))
        case Command.readBattery where authenticated:
            return notify(Command.readBattery, [0] + sampleBattery())
        case Command.readVehicle where authenticated:
            return notify(Command.readVehicle, [0] + sampleSettings())
        case Command.readBatteryExtra where authenticated:
            return notify(Command.readBatteryExtra, [0, 0, 0])  // both sign states positive
        case Command.readFirmware where authenticated:
            return notify(Command.readFirmware, [0] + Array("1234".utf8) + Array("0011".utf8) + Array("0205".utf8))
        default:
            return authenticated ? notify(cmd, [0]) : []
        }
    }

    private func sampleBattery() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 24)
        d[1] = 78                                  // 78%
        le(&d, 2, 52345, 4)                        // 52.345 V
        le(&d, 6, 1500, 4)                         // 1.5 A draw
        d[10] = 97                                 // health 97%
        d[11] = 24                                 // 24 °C
        d[12] = locked ? 0 : 0                     // charging state
        return d
    }

    private func sampleSettings() -> [UInt8] {
        var d = [UInt8](repeating: 0, count: 32)
        d[2] = locked ? 1 : 0                      // lock
        d[7] = 1                                   // metric
        d[31] = 90                                 // charge limit 90%
        d[1] = 2                                   // drive mode (ECO on UT5 MAX)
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
