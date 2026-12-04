// The guided model check (TestFlight): what a tester's run records and sends, built so nothing that could
// identify the tester or unlock their scooter leaves the phone.
//
// Never in a report: the owner key or anything derived from it (the auth and challenge frames), the serial and
// battery serial (0x74 / 0x75), the handlebar PIN (0x63 writes, 0x7A replies), the Bluetooth address, or the
// scooter's nickname. Only the serial's two-letter region (e.g. "US") is kept, because Volt's rules differ by
// region. Everything else is the scooter's own telemetry and what the tester answered.

import Foundation

public enum ModelCheck {
    /// Bumped when the report's shape changes, so the receiver can tell versions apart.
    public static let schemaVersion = 1
    /// Commands whose bytes are never recorded, either direction: owner check (0x30/0x31), PIN (0x63/0x7A),
    /// serials (0x74/0x75).
    public static let redactedCommands: Set<UInt8> = [0x30, 0x31, 0x63, 0x74, 0x75, 0x7a]
    /// A run keeps at most this many frames (the oldest go first); about 15 minutes of polling.
    public static let maxFrames = 3_000

    // MARK: Capture

    public struct FrameEntry: Codable, Equatable {
        /// Milliseconds since the check started.
        public let t: Int64
        /// "tx" (phone → scooter) or "rx".
        public let dir: String
        /// The command byte, when the bytes formed a frame.
        public let cmd: Int?
        /// Hex of the whole frame; nil when redacted or not a frame.
        public let hex: String?
        public let bytes: Int
        /// Why `hex` is missing: "redacted" or "unparsed".
        public let note: String?
    }

    /// Records the Bluetooth traffic during a check. Feed it from the BLE queue or main; it isn't thread-safe,
    /// so call it from one place.
    public final class FrameCapture {
        public private(set) var entries: [FrameEntry] = []
        public private(set) var dropped = 0
        private let startMs: Int64
        private var decoder = NaveeProtocol.Decoder()

        public init(startMs: Int64) { self.startMs = startMs }

        public func record(outgoing: Bool, _ bytes: [UInt8], nowMs: Int64) {
            let t = nowMs - startMs
            if outgoing {
                // Outbound frames are whole: 55 AA [flag] [cmd] [len] … [sum] FE FD.
                let cmd: UInt8? = bytes.count >= 5 && bytes[0] == 0x55 && bytes[1] == 0xAA ? bytes[3] : nil
                append(t: t, dir: "tx", cmd: cmd, frame: bytes)
            } else {
                // Inbound notifications can arrive split or joined; decode them as the session does.
                let frames = decoder.feed(bytes)
                if frames.isEmpty {
                    // A partial frame (the rest comes next) or noise: its bytes can't be checked, so keep the count only.
                    append(t: t, dir: "rx", cmd: nil, frame: nil, count: bytes.count)
                }
                for f in frames { append(t: t, dir: "rx", cmd: f.cmd, frame: [f.flag, f.cmd] + f.data) }
            }
        }

        private func append(t: Int64, dir: String, cmd: UInt8?, frame: [UInt8]?, count: Int? = nil) {
            let n = count ?? frame?.count ?? 0
            let entry: FrameEntry
            if let cmd, ModelCheck.redactedCommands.contains(cmd) {
                entry = FrameEntry(t: t, dir: dir, cmd: Int(cmd), hex: nil, bytes: n, note: "redacted")
            } else if let frame, cmd != nil {
                entry = FrameEntry(t: t, dir: dir, cmd: Int(cmd!), hex: Hex.encode(frame).lowercased(), bytes: n, note: nil)
            } else {
                entry = FrameEntry(t: t, dir: dir, cmd: nil, hex: nil, bytes: n, note: "unparsed")
            }
            entries.append(entry)
            if entries.count > ModelCheck.maxFrames { entries.removeFirst(); dropped += 1 }
        }
    }

    // MARK: Readings

    /// Every reading the scooter reported at a moment, by field name, without the serial or PIN state.
    public struct Snapshot: Codable, Equatable {
        public let step: String
        public let t: Int64
        public let values: [String: String]
    }

    static let excludedReadings: Set<String> = ["serial", "pinEnabled", "pinConfigured"]

    public static func snapshot(_ r: Readings, step: String, t: Int64) -> Snapshot {
        var values: [String: String] = [:]
        for child in Mirror(reflecting: r).children {
            guard let name = child.label, !excludedReadings.contains(name) else { continue }
            let inner = Mirror(reflecting: child.value)
            // Optionals: skip nil, unwrap the rest.
            if inner.displayStyle == .optional {
                guard let some = inner.children.first?.value else { continue }
                values[name] = "\(some)"
            } else {
                values[name] = "\(child.value)"
            }
        }
        return Snapshot(step: step, t: t, values: values)
    }

    /// The region letters of a NAVEE serial ("N2418000US1234567" → "US"), or nil if it doesn't look like one.
    public static func region(fromSerial serial: String?) -> String? {
        guard let s = serial.map(Session.normalizedSerial), s.count >= 10 else { return nil }
        let chars = Array(s)
        let region = String(chars[8...9])
        return region.allSatisfy({ $0.isASCII && $0.isUppercase }) ? region : nil
    }

    // MARK: Report

    /// The tester pressing a drive mode on the handlebar, and what the scooter reported then.
    public struct ModeSample: Codable, Equatable {
        public let mode: String
        public let raw: Int?
        public let shownAs: String
        public init(mode: String, raw: Int?, shownAs: String) { self.mode = mode; self.raw = raw; self.shownAs = shownAs }
    }

    public struct Answer: Codable, Equatable {
        public let question: String
        public let answer: String
        public init(question: String, answer: String) { self.question = question; self.answer = answer }
    }

    /// One setting changed and changed back during the optional controls step.
    public struct ControlTry: Codable, Equatable {
        public let key: String
        public let from: Int?
        public let to: Int
        /// "confirmed", "acknowledged", "failed: …", "refused: …" or "no answer".
        public let outcome: String
        public let restored: String
        public init(key: String, from: Int?, to: Int, outcome: String, restored: String) {
            self.key = key; self.from = from; self.to = to; self.outcome = outcome; self.restored = restored
        }
    }

    public struct Report: Codable, Equatable {
        public var schema = ModelCheck.schemaVersion
        public var reportID: String
        public var createdAt: String
        public var app: [String: String]
        public var advertisedID: Int
        public var catalogName: String
        /// The model the tester says they have (may differ from the catalog's guess).
        public var testerModel: String
        public var region: String?
        public var firmware: [String: String]
        public var snapshots: [Snapshot] = []
        public var modes: [ModeSample] = []
        public var answers: [Answer] = []
        public var controls: [ControlTry] = []
        public var frames: [FrameEntry] = []
        public var framesDropped = 0
        public var notes: String = ""
        /// Optional, only if the tester typed one: how to reach them about this report.
        public var contact: String = ""

        public init(reportID: String, createdAt: String, app: [String: String], advertisedID: Int,
                    testerModel: String, readings: Readings) {
            self.reportID = reportID
            self.createdAt = createdAt
            self.app = app
            self.advertisedID = advertisedID
            self.catalogName = ModelCatalog.name(for: advertisedID)
            self.testerModel = testerModel
            self.region = ModelCheck.region(fromSerial: readings.serial)
            var fw: [String: String] = [:]
            if let v = readings.meterVersion { fw["meter"] = v }
            if let v = readings.controllerVersion { fw["controller"] = v }
            if let v = readings.batteryVersion { fw["battery"] = v }
            self.firmware = fw
        }

        public func json() throws -> Data {
            let e = JSONEncoder()
            e.outputFormatting = [.sortedKeys]
            return try e.encode(self)
        }
    }

    // MARK: Script

    /// The drive modes the tester is asked to press, in order. "Not on my scooter" is always offered.
    public static let modesToPress = ["Walk", "Drive (D / Eco)", "Sport"]

    /// Reversible controls the optional step may toggle and restore, in order of preference: ones that change
    /// nothing about how the scooter rides. Only those the model actually offers are tried.
    public static let safeControlKeys = ["turn_sound", "display_units", "auto_sensor"]

    public static func controlsToTry(modelID: Int) -> [ScooterSetting] {
        safeControlKeys.compactMap { key in
            guard let s = SettingsCatalog.setting(key), let r = s.rule(for: modelID), r.evidence != .experimental,
                  case .toggle = s.kind(for: modelID) else {
                // display_units is a two-option choice, also fine to flip.
                if key == "display_units", let s = SettingsCatalog.setting(key), let r = s.rule(for: modelID),
                   r.evidence != .experimental { return s }
                return nil
            }
            return s
        }
    }
}
