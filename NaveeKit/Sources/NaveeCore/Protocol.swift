// NAVEE Bluetooth framing, ported from Volt's Protocol.java (MIT, JJRicks/volt).
//
// Wire format, phone → scooter:
//   reads:  55 AA flag cmd checksum FE FD                  (no length byte, no payload)
//   writes: 55 AA flag cmd len payload… checksum FE FD
// Scooter → phone notifications always carry a length byte; their data starts with a status byte (0 = OK).
// checksum = low byte of the sum of every byte before it. Some models (N65i) leave the leading 0x55 out of
// the sum on notifications; a connection keeps whichever style its first good frame used.

public enum ProtocolError: Error, Equatable, CustomStringConvertible {
    case invalid(String)
    public var description: String {
        switch self { case .invalid(let m): return m }
    }
}

@inline(__always) private func require(_ condition: Bool, _ message: String) throws {
    if !condition { throw ProtocolError.invalid(message) }
}

public enum Command {
    public static let auth: UInt8 = 0x30
    public static let challengeReply: UInt8 = 0x31
    public static let release: UInt8 = 0x50
    public static let lock: UInt8 = 0x51
    public static let proximityKey: UInt8 = 0x61

    public static let readVehicle: UInt8 = 0x70      // settings / status
    public static let readDrive: UInt8 = 0x71
    public static let readBattery: UInt8 = 0x72
    public static let readFirmware: UInt8 = 0x73
    public static let readSerial: UInt8 = 0x74
    public static let readBatterySerial: UInt8 = 0x75
    public static let readHistory: UInt8 = 0x76
    public static let readBatteryExtra: UInt8 = 0x79  // current / temperature sign states
    /// Sensitive: only inside an explicit owner PIN workflow.
    public static let readPin: UInt8 = 0x7a
    public static let readFaults: UInt8 = 0x7b

    public static let pushHome: UInt8 = 0x90
    public static let pushRideV0: UInt8 = 0x91
    public static let pushRideV1: UInt8 = 0x92

    public static let reads: Set<UInt8> = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x79, 0x7a, 0x7b]
}

public enum NaveeProtocol {
    public static let keyCount = 5

    /// Challenge keys built into the official app (public; they prove "the app", not the account).
    static let keys: [[UInt8]] = [
        "a0a1a2a3a4a5a6a7a8a9aaabacadaeaf",
        "446d10726dbe05f662dfaaf01327303f",
        "a285ccec814fe961742995e8eba92247",
        "3fee80ff96df5cf542eaac93281fe529",
        "4eb4d464d6ef53ed6ce94558de9a5ee3",
    ].map { Hex.decode($0)! }

    /// The key selector Volt uses on every connection.
    public static let defaultKeyIndex = 1

    // MARK: Outbound frames

    /// A read request: no payload, no length byte.
    public static func read(_ cmd: UInt8) throws -> [UInt8] {
        try require(Command.reads.contains(cmd), "0x\(Hex.encode([cmd])) is not a known read")
        return encode(cmd: cmd, data: [], lengthPresent: false, flag: 0)
    }

    /// The owner check. identity = six bytes; role 0 = owner, 1 = shared user.
    public static func auth(identity: [UInt8], keyIndex: Int = defaultKeyIndex, role: Int = 0, encryptedFlag: Bool = false) throws -> [UInt8] {
        try require(identity.count == 6, "Owner identity must contain six bytes")
        try require((0..<keyCount).contains(keyIndex), "Authentication key index must be 0 through 4")
        try require(role == 0 || role == 1, "Role must be owner (0) or shared user (1)")
        var data = [UInt8](repeating: 0, count: 9)
        data[0] = UInt8(keyIndex)
        data[1] = UInt8(role)
        data.replaceSubrange(2..<8, with: identity)
        return encode(cmd: Command.auth, data: data, lengthPresent: true, flag: encryptedFlag ? 1 : 0)
    }

    /// Answer to an 0x30 challenge notification.
    /// Legacy reply: status + 16-byte challenge → AES. Extended: status + method + challenge; method 0 = XOR, else AES.
    public static func challengeResponse(to notification: Frame, keyIndex: Int = defaultKeyIndex) throws -> [UInt8] {
        try require(notification.cmd == Command.auth, "Expected an authentication notification")
        try require(notification.status == 0, "Scooter rejected authentication")
        try require((0..<keyCount).contains(keyIndex), "Authentication key index must be 0 through 4")
        let data = notification.data
        try require(data.count > 1, "Authentication completed without a challenge")
        var offset = 1
        var xor = false
        if data.count > 17 {
            xor = data[1] == 0
            offset = 2
        }
        let challenge = Array(data[offset...])
        let key = keys[keyIndex]
        let response: [UInt8]
        if xor {
            try require(challenge.count == 16, "XOR challenge must contain sixteen bytes")
            response = (0..<16).map { challenge[$0] ^ key[$0] }
        } else {
            try require(challenge.count >= 16 && challenge.count % 16 == 0, "AES challenge must contain whole blocks")
            response = AES128.encryptECB(challenge, key: key)
        }
        return try write(Command.challengeReply, response)
    }

    /// Lock (true) or unlock (false).
    public static func lock(_ locked: Bool) -> [UInt8] {
        encode(cmd: Command.lock, data: [locked ? 1 : 0], lengthPresent: true, flag: 0)
    }

    /// Generic write for allow-listed commands with validated payloads.
    public static func write(_ cmd: UInt8, _ payload: [UInt8]) throws -> [UInt8] {
        switch cmd {
        case Command.challengeReply:
            try require(payload.count >= 16 && payload.count <= 240 && payload.count % 16 == 0,
                        "Challenge response must contain whole AES blocks")
        case Command.lock:
            try require(payload.count == 1 && payload[0] <= 1, "Lock takes one byte, 0 or 1")
        default:
            // Release (0x50), firmware, reset and anything unmapped are refused until deliberately added.
            throw ProtocolError.invalid("0x\(Hex.encode([cmd])) is outside the control allowlist")
        }
        return encode(cmd: cmd, data: payload, lengthPresent: true, flag: 0)
    }

    /// The opcodes the writable-settings layer (Settings.swift) is allowed to send. Deliberately excludes
    /// release (0x50), firmware/reset, PIN (0x63/0x7a) and anything sensitive — those are not reachable here.
    static let settingCommands: Set<UInt8> = [
        0x51, 0x52, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x5e, 0x5f, 0x60, 0x61, 0x6a, 0x6b, 0x6c, 0x6d, 0x6e, 0x6f, 0x81, 0x82,
    ]

    /// Frame a validated settings write. The Settings catalog is the source of truth for value domains; this
    /// is the final guardrail: a known setting opcode and a short payload only.
    public static func settingWrite(_ cmd: UInt8, _ payload: [UInt8]) throws -> [UInt8] {
        try require(settingCommands.contains(cmd), "0x\(Hex.encode([cmd])) is not a settings opcode")
        try require(payload.count >= 1 && payload.count <= 4, "Settings payload must be 1–4 bytes")
        return encode(cmd: cmd, data: payload, lengthPresent: true, flag: 0)
    }

    // MARK: Handlebar PIN (0x63)
    //
    // Deliberately NOT in settingCommands: the PIN is built only here, by these two functions, so a generic
    // settings write can never touch it. From the official app's DevicePasswordActivity: set = [0x63][01 01 d0
    // d1 d2 d3] with four raw digit bytes 0-9; off = [0x63][00 00 00 00 00 00].
    static let pinOpcode: UInt8 = 0x63

    /// A "set 4-digit handlebar PIN" frame. `digits` must be exactly four bytes, each 0...9.
    public static func setPin(_ digits: [UInt8]) throws -> [UInt8] {
        try require(digits.count == 4 && digits.allSatisfy { $0 <= 9 }, "A handlebar PIN is four digits, each 0-9")
        return encode(cmd: pinOpcode, data: [1, 1] + digits, lengthPresent: true, flag: 0)
    }

    /// A "turn the handlebar PIN lock off" frame.
    public static func clearPin() -> [UInt8] {
        encode(cmd: pinOpcode, data: [0, 0, 0, 0, 0, 0], lengthPresent: true, flag: 0)
    }

    // MARK: Scooter clock and charge start (0x6F sub 6 / sub 3)
    //
    // Both carry local time as four big-endian bytes of seconds (Volt's WireCommands.localTime). Built only here:
    // the generic writer's 1–4 byte payload rule keeps them off that path. The official app sets the clock after
    // the owner check; the scooter's clock can't be read back, so a charge start is always sent right after it.
    static let clockSelector: UInt8 = 6
    static let chargeStartSelector: UInt8 = 3

    public static func localTime(selector: UInt8, unixSeconds: Int64, tzOffsetSeconds: Int) throws -> [UInt8] {
        try require(selector == clockSelector || selector == chargeStartSelector, "Not a local-time selector")
        try require(abs(tzOffsetSeconds) <= 18 * 3600, "Timezone offset is invalid")
        let local = unixSeconds + Int64(tzOffsetSeconds)
        try require(unixSeconds > 0 && local > 0 && local <= 0xffff_ffff, "Timestamp must fit the scooter's four-byte clock")
        return encode(cmd: 0x6f, data: [selector, UInt8(local >> 24 & 0xff), UInt8(local >> 16 & 0xff),
                                       UInt8(local >> 8 & 0xff), UInt8(local & 0xff)], lengthPresent: true, flag: 0)
    }

    // MARK: Release / unbind (0x50)
    //
    // Also deliberately OFF settingCommands and refused by the generic writer. The official app sends this
    // (k(80, 1) = [0x50][01]) after its cloud unbind; it clears the scooter's stored owner so another app or a
    // new key can claim it. Built only here and sent only by Session.release.
    static let releaseOpcode: UInt8 = 0x50

    /// A "release / unbind this scooter" frame: clears the scooter's owner so it will adopt the next key offered.
    public static func release() -> [UInt8] {
        encode(cmd: releaseOpcode, data: [1], lengthPresent: true, flag: 0)
    }

    static func encode(cmd: UInt8, data: [UInt8], lengthPresent: Bool, flag: UInt8) -> [UInt8] {
        var packet: [UInt8] = [0x55, 0xAA, flag, cmd]
        if lengthPresent { packet.append(UInt8(data.count)) }
        packet += data
        packet.append(checksum(packet[...]))
        packet += [0xFE, 0xFD]
        return packet
    }

    static func checksum(_ bytes: ArraySlice<UInt8>) -> UInt8 {
        var sum = 0
        for b in bytes { sum &+= Int(b) }
        return UInt8(truncatingIfNeeded: sum)
    }

    // MARK: Inbound frames

    public enum ChecksumStyle: Equatable { case standard, afterHeader }

    public struct Frame: Equatable {
        public let cmd: UInt8
        public let flag: UInt8
        /// Full notification data: status byte at index 0, then the payload.
        public let data: [UInt8]
        public let checksum: ChecksumStyle

        public var status: UInt8 { data[0] }
        public var payload: [UInt8] { Array(data.dropFirst()) }
    }

    /// Parses one complete scooter notification (never an outbound read request).
    public static func parse(_ packet: [UInt8]) throws -> Frame {
        try require(packet.count >= 9, "Notification is too short")
        try require(packet[0] == 0x55 && packet[1] == 0xAA, "Bad notification header")
        try require(packet[2] <= 1, "Unknown encryption flag")
        let length = Int(packet[4])
        try require(length >= 1 && packet.count == length + 8, "Notification length mismatch")
        try require(packet[packet.count - 2] == 0xFE && packet[packet.count - 1] == 0xFD, "Bad notification footer")
        let received = packet[packet.count - 3]
        let sum = checksum(packet[0..<(packet.count - 3)])
        let style: ChecksumStyle
        if received == sum { style = .standard }
        else if received == sum &- 0x55 { style = .afterHeader }
        else { throw ProtocolError.invalid("Notification checksum mismatch") }
        return Frame(cmd: packet[3], flag: packet[2], data: Array(packet[5..<(5 + length)]), checksum: style)
    }

    /// Bounded reassembler for fragmented and coalesced notifications. Reset on every new connection.
    public struct Decoder {
        static let maxFrame = 263
        private var buffer: [UInt8] = []
        public private(set) var rejectedBytes = 0
        public private(set) var invalidFrames = 0
        public private(set) var checksum: ChecksumStyle?

        public init() {}

        public var bufferedBytes: Int { buffer.count }

        public mutating func reset() {
            buffer.removeAll(keepingCapacity: true)
            checksum = nil
        }

        public mutating func feed(_ bytes: [UInt8]) -> [Frame] {
            var frames: [Frame] = []
            for b in bytes {
                if buffer.count == Self.maxFrame {
                    buffer.removeFirst()
                    rejectedBytes += 1
                }
                buffer.append(b)
                drain(into: &frames)
            }
            return frames
        }

        private mutating func drain(into frames: inout [Frame]) {
            while buffer.count >= 2 {
                if buffer[0] != 0x55 || buffer[1] != 0xAA {
                    buffer.removeFirst(); rejectedBytes += 1; continue
                }
                if buffer.count < 5 { return }
                let length = Int(buffer[4])
                if buffer[2] > 1 || length == 0 {
                    buffer.removeFirst(); rejectedBytes += 1; continue
                }
                let total = length + 8
                if buffer.count < total { return }
                if let frame = try? NaveeProtocol.parse(Array(buffer[0..<total])),
                   checksum == nil || frame.checksum == checksum {
                    checksum = frame.checksum
                    frames.append(frame)
                    buffer.removeFirst(total)
                } else {
                    buffer.removeFirst(); rejectedBytes += 1; invalidFrames += 1
                }
            }
        }
    }
}
