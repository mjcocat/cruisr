// Writable scooter settings, ported from Volt's ScooterCommands + WireCommands (JJRicks/volt, MIT).
//
// IMPORTANT: except `lock`, these write commands are NOT yet verified on real NAVEE hardware. They reproduce
// the opcodes, selectors and value domains Volt uses for the UT5 MAX, and the two models the owner has
// (UT5 MAX 25382, ST3 Pro 23452). Each is strictly range-checked before it can be sent. Treat `verified ==
// false` controls as "should work, test one at a time." The in-app demo (FakeScooter) exercises them fully.
//
// Wire forms (from WireCommands.java):
//   scalar(cmd, v)              -> [cmd][v]
//   selector(cmd, sel, v)       -> [cmd][sel][v]
//   enabledCap(cmd, sel, kmh)   -> value byte = enabled ? (kmh|0x80) : 0 ; one-byte form when sel < 0

public enum SettingKind: Equatable {
    case toggle                 // off/on
    case choice([SettingOption]) // pick one of a fixed list
    case speedCap(min: Int, max: Int) // 0 = off, else min...max km/h with enable bit
}

public struct SettingOption: Equatable {
    public let label: String
    public let value: Int
    public init(_ label: String, _ value: Int) { self.label = label; self.value = value }
}

public struct ScooterSetting: Equatable {
    public enum Group: String { case security = "Security", ride = "Ride", battery = "Battery",
                                     lightsSound = "Lights & sound", preferences = "Preferences" }
    public enum Wire: Equatable { case scalar(UInt8); case selector(UInt8, UInt8); case speedCap(UInt8, Int) }

    public let key: String
    public let label: String
    public let group: Group
    public let kind: SettingKind
    public let wire: Wire
    /// Which owner models expose this control (by advertised model ID).
    public let models: Set<Int>
    /// true only where the command is confirmed against a real scooter (today: lock).
    public let verified: Bool
    /// The Readings keypath name this setting reads back from, for showing current state (nil if not parsed).
    public let readback: String?

    static let UT5 = 25382, ST3 = 23452

    /// Build the wire frame for a value, or throw if the value is outside the setting's domain.
    public func frame(_ value: Int) throws -> [UInt8] {
        guard allows(value) else { throw ProtocolError.invalid("\(value) is outside \(key)'s allowed range") }
        switch wire {
        case .scalar(let cmd):
            return try NaveeProtocol.settingWrite(cmd, [UInt8(value & 0xFF)])
        case .selector(let cmd, let sel):
            return try NaveeProtocol.settingWrite(cmd, [sel, UInt8(value & 0xFF)])
        case .speedCap(let cmd, let selector):
            let enabled = value != 0
            let v = UInt8(enabled ? (value | 0x80) : 0)
            return selector < 0
                ? try NaveeProtocol.settingWrite(cmd, [v])
                : try NaveeProtocol.settingWrite(cmd, [UInt8(selector), v])
        }
    }

    public func allows(_ value: Int) -> Bool {
        switch kind {
        case .toggle: return value == 0 || value == 1
        case .choice(let options): return options.contains { $0.value == value }
        case .speedCap(let lo, let hi): return value == 0 || (value >= lo && value <= hi)
        }
    }

    public func supports(modelID: Int) -> Bool { models.contains(modelID) }
}

public enum SettingsCatalog {
    private static let both: Set<Int> = [ScooterSetting.UT5, ScooterSetting.ST3]

    /// The curated, model-appropriate set. Order is display order within groups.
    public static let all: [ScooterSetting] = [
        ScooterSetting(key: "lock", label: "Lock", group: .security, kind: .toggle,
                       wire: .scalar(Command.lock), models: both, verified: true, readback: "locked"),
        ScooterSetting(key: "proximity_key", label: "Proximity unlock", group: .security, kind: .toggle,
                       wire: .scalar(Command.proximityKey), models: both, verified: false, readback: "proximityKeyRaw"),

        ScooterSetting(key: "cruise_control", label: "Cruise control", group: .ride, kind: .toggle,
                       wire: .scalar(0x52), models: both, verified: false, readback: "cruiseControlRaw"),
        ScooterSetting(key: "traction_control", label: "Traction control", group: .ride, kind: .toggle,
                       wire: .scalar(0x5f), models: both, verified: false, readback: "tractionControlRaw"),
        ScooterSetting(key: "energy_recovery", label: "Energy recovery", group: .ride,
                       kind: .choice([.init("Off", 0), .init("Low", 30), .init("Medium", 60), .init("High", 90)]),
                       wire: .scalar(0x53), models: both, verified: false, readback: "energyRecoveryRaw"),
        ScooterSetting(key: "acceleration", label: "Acceleration", group: .ride,
                       kind: .choice([.init("Eco", 3), .init("Turbo", 5)]),
                       wire: .scalar(0x58), models: [ScooterSetting.UT5], verified: false, readback: nil),
        ScooterSetting(key: "maximum_speed", label: "Top speed", group: .ride,
                       kind: .choice([.init("25 km/h", 25), .init("32 km/h", 32), .init("40 km/h", 40), .init("50 km/h", 50)]),
                       wire: .selector(0x6e, 1), models: [ScooterSetting.UT5], verified: false, readback: "maxSpeedRaw"),
        ScooterSetting(key: "speed_limit", label: "Overall speed limit", group: .ride,
                       kind: .speedCap(min: 8, max: 32),
                       wire: .speedCap(0x6b, -1), models: both, verified: false, readback: "speedLimitRaw"),
        // Per-mode (D/Drive) cap. The official app stops at 20 km/h; we allow up to the overall-limit
        // ceiling (32) so the mode can run faster. It can never exceed the overall speed_limit or the
        // region lock — a per-mode cap only reduces speed within those — so raising the slider is safe.
        // Firmware may still reject a value above its own range; the setting is unverified.
        ScooterSetting(key: "drive_speed_limit", label: "Drive-mode speed limit", group: .ride,
                       kind: .speedCap(min: 5, max: 32),
                       wire: .speedCap(0x6e, 3), models: both, verified: false, readback: "driveSpeedLimitRaw"),

        ScooterSetting(key: "charge_limit", label: "Charge limit", group: .battery,
                       kind: .choice([.init("80%", 80), .init("85%", 85), .init("90%", 90), .init("95%", 95), .init("100%", 100)]),
                       wire: .selector(0x6f, 4), models: both, verified: false, readback: "chargeLimitPercent"),

        ScooterSetting(key: "turn_sound", label: "Turn signal sound", group: .lightsSound, kind: .toggle,
                       wire: .scalar(0x60), models: both, verified: false, readback: "turnSoundRaw"),

        ScooterSetting(key: "display_units", label: "Display units", group: .preferences,
                       kind: .choice([.init("Miles / mph", 0), .init("Kilometers / km/h", 1)]),
                       wire: .scalar(0x55), models: both, verified: false, readback: "metricUnits"),
        ScooterSetting(key: "range_algorithm", label: "Range estimate", group: .preferences,
                       kind: .choice([.init("Theoretical", 0), .init("Actual riding", 1), .init("D-mode", 2),
                                      .init("Sport", 3), .init("Eco", 4)]),
                       wire: .scalar(0x56), models: both, verified: false, readback: "rangeAlgorithmRaw"),
    ]

    public static func forModel(_ modelID: Int) -> [ScooterSetting] {
        // Unknown model: show the UT5 baseline so the UI is still useful.
        let id = all.contains(where: { $0.supports(modelID: modelID) }) ? modelID : ScooterSetting.UT5
        return all.filter { $0.supports(modelID: id) }
    }

    public static func grouped(_ modelID: Int) -> [(ScooterSetting.Group, [ScooterSetting])] {
        let order: [ScooterSetting.Group] = [.security, .ride, .battery, .lightsSound, .preferences]
        let settings = forModel(modelID)
        return order.compactMap { g in
            let items = settings.filter { $0.group == g }
            return items.isEmpty ? nil : (g, items)
        }
    }
}
