// Writable scooter settings, ported from Volt's ScooterCommands + WireCommands (JJRicks/volt, MIT).
//
// Which controls each model gets, how sure we are of each, and what must be true before one is sent all come
// from Volt's per-model rules (ModelRegistry / CapabilityResolver), exported in Volt's controls parity file
// (NaveeKit/Tests/NaveeCoreTests/Parity/controls-trim.json; ParityTests checks the frames and domains).
// The owner's two models (UT5 MAX 25382, ST3 Pro 23452) have hand-checked rules below. Every other model in
// ModelCatalog gets Volt's rules for it, generated from the same export (VoltModelRules.swift). A model ID Volt
// doesn't know gets readings and Lock only, never another model's controls.
//
// Wire forms (from WireCommands.java):
//   scalar(cmd, v)              -> [cmd][v]
//   selector(cmd, sel, v)       -> [cmd][sel][v]
//   enabledCap(cmd, sel, kmh)   -> value byte = enabled ? (kmh|0x80) : 0 ; one-byte form when sel < 0
//   light(cmd, target, slot, v) -> [cmd][target][slot][v]   (0x6D: target 4 = strip light, 5 = star light)

public enum SettingKind: Equatable {
    case toggle                 // off/on
    case choice([SettingOption]) // pick one of a fixed list
    case speedCap(min: Int, max: Int) // 0 = off, else min...max km/h with enable bit
    case level(min: Int, max: Int)    // a plain km/h value, min...max (start speed)
    case ambient                      // ST3 Pro ambient light: 0 = off, 1...15 = animation x color (AmbientLight)
}

/// The ST3 Pro's ambient (deck) light, from a capture of the official app (Dec 2026), not Volt.
/// Write: 0x5E [code]. 0 turns it off; 1...15 turns it on with that style. Read back at 0x70 byte 10:
/// bit 4 = on, low nibble = the style (kept while off). Codes run color-major, code = color * 3 + slot + 1, with
/// slots Always On / Breathing / Flowing. The app offers Always On in the four solid colors only, Breathing and
/// Flowing in those plus rainbow, and Marquee in rainbow only — which takes the spare rainbow/Always On code, 13.
public enum AmbientLight {
    public static let animations = ["Always On", "Breathing", "Flowing", "Marquee"]
    public static let colors = ["Red", "Green", "Blue", "Purple", "Rainbow"]
    public static let rainbow = 4, marquee = 3
    static let marqueeCode = 13

    /// The colors the official app offers with an animation.
    public static func colors(for animation: Int) -> [Int] {
        switch animation {
        case 0: return [0, 1, 2, 3]
        case marquee: return [rainbow]
        default: return [0, 1, 2, 3, rainbow]
        }
    }

    /// The code for a choice, kept to combinations the app offers: Marquee is always rainbow, and Always On with
    /// rainbow falls back to blue.
    public static func code(color: Int, animation: Int) -> Int {
        if animation == marquee { return marqueeCode }
        let c = colors(for: animation).contains(color) ? color : 2
        return c * 3 + animation + 1
    }
    public static func animation(of code: Int) -> Int { code == marqueeCode ? marquee : (code - 1) % 3 }
    public static func color(of code: Int) -> Int { code == marqueeCode ? rainbow : (code - 1) / 3 }
    /// The style the scooter last used, for turning it back on (falls back to Rainbow / Flowing).
    public static func isValidStyle(_ code: Int) -> Bool { (1...15).contains(code) }
}

public struct SettingOption: Equatable {
    public let label: String
    public let value: Int
    public init(_ label: String, _ value: Int) { self.label = label; self.value = value }
}


/// How sure we are that a control works on a given model.
public enum Evidence: String, Equatable {
    /// Confirmed on this model's hardware by Volt (Android) or by us.
    case confirmed
    /// The official NAVEE app sends this for this model, but no one has confirmed it on hardware yet.
    case official
    /// The official app hides it for this model; Volt offers it only as an experiment. Hidden by default.
    case experimental
}

/// What must be true before a change is sent (Volt's CapabilityResolver preconditions).
public struct Gate: OptionSet, Equatable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// A status (0x70) reply no older than `Session.statusMaxAgeMs`.
    public static let freshStatus = Gate(rawValue: 1)
    /// A motion report (0x90/0x92) within `Session.motionMaxAgeMs` showing 0 km/h.
    public static let stationary = Gate(rawValue: 2)
    /// The scooter reports itself unlocked.
    public static let unlocked = Gate(rawValue: 4)
    /// Firmware versions have been read (the official app checks them first for these controls).
    public static let firmwareRead = Gate(rawValue: 8)
    /// The handlebar PIN is set and turned on (read with 0x7A). Proximity unlock needs it.
    public static let pinEnabled = Gate(rawValue: 16)
}

/// One model's rule for one control.
public struct ModelRule: Equatable {
    public let evidence: Evidence
    public let gate: Gate
    /// A model-specific value list, when it differs from the control's default.
    public let kind: SettingKind?
    public init(_ evidence: Evidence, _ gate: Gate, kind: SettingKind? = nil) {
        self.evidence = evidence; self.gate = gate; self.kind = kind
    }
}

public struct ScooterSetting: Equatable {
    public enum Group: String { case security = "Security", ride = "Ride", battery = "Battery",
                                     lightsSound = "Lights & sound", preferences = "Preferences" }
    public enum Wire: Equatable {
        case scalar(UInt8); case selector(UInt8, UInt8); case speedCap(UInt8, Int)
        /// The UT5 MAX's strip and star lights: [target, slot, value] (Volt's WireCommands.light).
        case light(UInt8, target: UInt8, slot: UInt8)
    }

    public let key: String
    public let label: String
    public let group: Group
    /// The default value list; a model rule can replace it (`kind(for:)`).
    public let kind: SettingKind
    public let wire: Wire
    /// Per advertised model ID: evidence, preconditions and any model-specific values. No entry = not offered.
    public let rules: [Int: ModelRule]
    /// The Readings keypath name this setting reads back from, for showing current state and confirming a
    /// change (nil if not parsed).
    public let readback: String?

    static let UT5 = 25382, ST3 = 23452

    public func rule(for modelID: Int) -> ModelRule? {
        if let r = rules[modelID] { return r }
        // An unmapped model gets Lock only, with the strictest preconditions.
        return key == "lock" ? ModelRule(.official, [.freshStatus, .stationary]) : nil
    }

    public func kind(for modelID: Int) -> SettingKind { rule(for: modelID)?.kind ?? kind }
    public func evidence(for modelID: Int) -> Evidence? { rule(for: modelID)?.evidence }
    public func isConfirmed(for modelID: Int) -> Bool { evidence(for: modelID) == .confirmed }
    public func supports(modelID: Int) -> Bool { rule(for: modelID) != nil }

    /// Build the wire frame for a value, or throw if the value is outside the setting's domain for this model.
    /// Without a model, the default domain applies.
    public func frame(_ value: Int, modelID: Int? = nil) throws -> [UInt8] {
        guard allows(value, modelID: modelID) else { throw ProtocolError.invalid("\(value) is outside \(key)'s allowed range") }
        switch wire {
        case .scalar(let cmd):
            return try NaveeProtocol.settingWrite(cmd, [UInt8(value & 0xFF)])
        case .selector(let cmd, let sel):
            return try NaveeProtocol.settingWrite(cmd, [sel, UInt8(value & 0xFF)])
        case .light(let cmd, let target, let slot):
            return try NaveeProtocol.settingWrite(cmd, [target, slot, UInt8(value & 0xFF)])
        case .speedCap(let cmd, let selector):
            let enabled = value != 0
            let v = UInt8(enabled ? (value | 0x80) : 0)
            return selector < 0
                ? try NaveeProtocol.settingWrite(cmd, [v])
                : try NaveeProtocol.settingWrite(cmd, [UInt8(selector), v])
        }
    }

    public func allows(_ value: Int, modelID: Int? = nil) -> Bool {
        switch modelID.map(kind(for:)) ?? kind {
        case .toggle: return value == 0 || value == 1
        case .choice(let options): return options.contains { $0.value == value }
        case .speedCap(let lo, let hi): return value == 0 || (value >= lo && value <= hi)
        case .level(let lo, let hi): return value >= lo && value <= hi
        case .ambient: return (0...15).contains(value)
        }
    }
}

public enum SettingsCatalog {
    private static let UT5 = ScooterSetting.UT5, ST3 = ScooterSetting.ST3
    private static let parked: Gate = [.freshStatus, .stationary]

    /// Every control, in display order within groups: the owner's two models' hand-checked rules, plus Volt's
    /// rules for every other model (VoltModelRules.swift).
    public static let all: [ScooterSetting] = handMapped.map { s in
        var rules = VoltModelRules.rules[s.key] ?? [:]
        for (id, rule) in s.rules { rules[id] = rule }
        return ScooterSetting(key: s.key, label: s.label, group: s.group, kind: s.kind, wire: s.wire,
                              rules: rules, readback: s.readback)
    }

    /// Every model with control rules of its own (beyond Lock), sorted.
    public static var mappedModels: [Int] { Array(Set(all.flatMap { $0.rules.keys })).sorted() }

    /// The owner's two models, checked on their hardware. Rules follow Volt's export for a US unit of each model.
    private static let handMapped: [ScooterSetting] = [
        // Lock: confirmed on our UT5 MAX and our ST3 Pro (Dec 2026).
        ScooterSetting(key: "lock", label: "Lock", group: .security, kind: .toggle, wire: .scalar(Command.lock),
                       rules: [UT5: .init(.confirmed, parked), ST3: .init(.confirmed, parked)],
                       readback: "locked"),
        // Proximity unlock: 0x61 [0/1], read back at 0x70 byte 13 bit 0. The scooter needs a handlebar PIN set and
        // turned on first, and some NAVEE scooters restart Bluetooth right after this change (Volt's
        // ProximityFollowUp), so the confirmation can arrive after an automatic reconnect.
        ScooterSetting(key: "proximity_key", label: "Proximity unlock", group: .security, kind: .toggle,
                       wire: .scalar(Command.proximityKey),
                       rules: [UT5: .init(.official, [.freshStatus, .stationary, .pinEnabled]),
                               ST3: .init(.confirmed, [.freshStatus, .stationary, .firmwareRead, .pinEnabled])],
                       readback: "proximityKeyRaw"),
        // Lock duration: how long a locked scooter stays on before switching itself off, which also ends Cruisr's
        // link (and any charge it was logging). 0x6F sub 2 [1 = 6 h, 2 = 12 h, 3 = 24 h], read back at 0x70 byte 34.
        // Verified by Volt on the UT5 MAX; the official app sends it to the ST3 Pro after a firmware check.
        ScooterSetting(key: "lock_expiry", label: "Stay on while locked", group: .security,
                       kind: .choice([.init("6 hours", 1), .init("12 hours", 2), .init("24 hours", 3)]),
                       wire: .selector(0x6f, 2),
                       rules: [UT5: .init(.confirmed, parked),
                               ST3: .init(.official, [.freshStatus, .stationary, .firmwareRead])],
                       readback: "lockExpiryRaw"),

        ScooterSetting(key: "cruise_control", label: "Cruise control", group: .ride, kind: .toggle, wire: .scalar(0x52),
                       rules: [UT5: .init(.confirmed, parked), ST3: .init(.confirmed, [.freshStatus, .stationary, .unlocked])],
                       readback: "cruiseControlRaw"),
        ScooterSetting(key: "traction_control", label: "Traction control", group: .ride, kind: .toggle, wire: .scalar(0x5f),
                       rules: [UT5: .init(.confirmed, parked), ST3: .init(.confirmed, parked)],
                       readback: "tractionControlRaw"),
        ScooterSetting(key: "energy_recovery", label: "Energy recovery", group: .ride,
                       kind: .choice([.init("Off", 0), .init("Low", 30), .init("Medium", 60), .init("High", 90)]),
                       wire: .scalar(0x53),
                       rules: [UT5: .init(.confirmed, parked), ST3: .init(.confirmed, [.freshStatus, .stationary, .unlocked])],
                       readback: "energyRecoveryRaw"),
        ScooterSetting(key: "acceleration", label: "Acceleration", group: .ride,
                       kind: .choice([.init("Eco", 3), .init("Turbo", 5)]), wire: .scalar(0x58),
                       rules: [UT5: .init(.experimental, parked), ST3: .init(.official, parked)],
                       // Read back at 0x70 byte 1 on the ST3 Pro (ReadingStore.settingsByteIsAcceleration). The UT5
                       // MAX doesn't report it, so there a change is only acknowledged.
                       readback: "accelerationRaw"),
        ScooterSetting(key: "maximum_speed", label: "Top speed", group: .ride,
                       kind: .choice([.init("25 km/h", 25), .init("32 km/h", 32), .init("40 km/h", 40), .init("50 km/h", 50)]),
                       wire: .selector(0x6e, 1),
                       rules: [UT5: .init(.confirmed, parked),
                               // The 2.2.0 app offers these presets for the ST3 Pro (PID 2345). A region cap in the
                               // controller firmware still bounds the top speed (22 km/h on DE units); on a US unit
                               // the higher presets apply. Raising past the firmware cap is ignored (see docs).
                               ST3: .init(.official, [.freshStatus, .stationary, .firmwareRead],
                                          kind: .choice([.init("25 km/h", 25), .init("30 km/h", 30),
                                                         .init("35 km/h", 35), .init("40 km/h", 40)]))],
                       readback: "maxSpeedRaw"),
        // Start speed (kick-start threshold): the motor engages only once the scooter is pushed to this speed.
        // 0 = zero-start. 0x6a [0...5 km/h], read back at 0x70 byte 19. The official app shows it as 0-3 mph.
        ScooterSetting(key: "start_speed", label: "Start speed", group: .ride, kind: .level(min: 0, max: 5),
                       wire: .scalar(0x6a),
                       rules: [UT5: .init(.confirmed, parked), ST3: .init(.confirmed, [.freshStatus, .stationary, .firmwareRead])],
                       readback: "startSpeedRaw"),
        // Hill assist (the official app's Hill Assist screen): 0x81 [sub, 0/1], all three read back as bits of 0x70
        // byte 37 (bit 0 walk assist, bit 1 power assist, bit 2 hill descent). Volt verified them on the UT5 MAX,
        // and our capture of the official app (Dec 2026) matches. Volt's keys: hill_start_assist = walk assist,
        // parking_assist = power assist.
        ScooterSetting(key: "hill_start_assist", label: "Walk assist", group: .ride, kind: .toggle,
                       wire: .selector(0x81, 1), rules: [UT5: .init(.confirmed, parked)], readback: "walkAssist"),
        ScooterSetting(key: "parking_assist", label: "Power assist", group: .ride, kind: .toggle,
                       wire: .selector(0x81, 2), rules: [UT5: .init(.confirmed, parked)], readback: "powerAssist"),
        ScooterSetting(key: "hill_descent_control", label: "Hill descent control", group: .ride, kind: .toggle,
                       wire: .selector(0x81, 3), rules: [UT5: .init(.confirmed, parked)], readback: "hillDescent"),
        // Overspeed control: 0x82 [0/1], read back at 0x70 byte 39. The official app offers it on the ST3 Pro and 26
        // other models (Volt maps it; no one has confirmed it on hardware). Not on the UT5 MAX, where Volt only has
        // it as a lab experiment and the official app doesn't show it.
        ScooterSetting(key: "overspeed_control", label: "Overspeed control", group: .ride, kind: .toggle,
                       wire: .scalar(0x82), rules: [ST3: .init(.official, parked)], readback: "overspeedRaw"),
        // Dual motor: 0x6E sub 2, read back at 0x70 byte 26. The official app offers it on the XT5 Ultra and UT5
        // Ultra X (other models through VoltModelRules). Not on the single-motor UT5 MAX.
        ScooterSetting(key: "dual_drive", label: "Motors", group: .ride,
                       kind: .choice([.init("Single motor", 0), .init("Dual motor", 1)]),
                       wire: .selector(0x6e, 2), rules: [:], readback: "dualDriveRaw"),

        // No overall (0x6B) or drive-mode (0x6E sub 3) speed caps: on the owner's ST3 Pro the overall cap cleared as
        // soon as the throttle was released (and was exceeded under acceleration), and the drive-mode cap was
        // ignored (Dec 2026). Top speed is the one speed control.

        // The official app hides the charge limit on the ST3 Pro.
        ScooterSetting(key: "charge_limit", label: "Charge limit", group: .battery,
                       kind: .choice([.init("80%", 80), .init("85%", 85), .init("90%", 90), .init("95%", 95), .init("100%", 100)]),
                       wire: .selector(0x6f, 4),
                       rules: [UT5: .init(.confirmed, parked)],
                       readback: "chargeLimitPercent"),

        // Scheduled charging on/off: 0x6F sub 1, read back at 0x70 byte 33. The start time is set with
        // Session.setChargeStart (clock, then start). Volt verified the stored settings on the UT5 MAX; whether
        // a charge actually waits and starts on time depends on the scooter keeping the clock it's given.
        ScooterSetting(key: "timed_charging", label: "Scheduled charging", group: .battery, kind: .toggle,
                       wire: .selector(0x6f, 1),
                       rules: [UT5: .init(.confirmed, parked)],
                       readback: "timedChargingRaw"),
        // Low battery mode: below 20 % the scooter limits its top speed to stretch the range. 0x6F sub 5, read back
        // at 0x70 byte 32. Volt verified it on the UT5 MAX; our capture of the official app matches.
        ScooterSetting(key: "low_power", label: "Low battery mode", group: .battery, kind: .toggle,
                       wire: .selector(0x6f, 5), rules: [UT5: .init(.confirmed, parked)], readback: "lowPowerRaw"),
        // Long range mode: 0x6F sub 7, read back at 0x70 byte 38. The official app offers it on the NT5 and NT3 models
        // (VoltModelRules); Volt only has it as a lab experiment on the UT5 MAX.
        ScooterSetting(key: "long_range_mode", label: "Long range mode", group: .battery, kind: .toggle,
                       wire: .selector(0x6f, 7), rules: [:], readback: "longRangeRaw"),

        // Volt keeps the key "headlight" for 0x54, but the official app's DeviceLightType for it is the tail light
        // (read back at 0x70 byte 4), so that's what we call it.
        ScooterSetting(key: "headlight", label: "Tail light", group: .lightsSound, kind: .toggle, wire: .scalar(0x54),
                       rules: [UT5: .init(.confirmed, [.freshStatus]), ST3: .init(.official, [.freshStatus, .unlocked])],
                       readback: "tailLightRaw"),
        // Light sensor: the headlight switches on by itself in the dark. 0x57, read back at 0x70 byte 8.
        ScooterSetting(key: "auto_sensor", label: "Auto-sensing headlight", group: .lightsSound, kind: .toggle, wire: .scalar(0x57),
                       rules: [UT5: .init(.confirmed, [.freshStatus]), ST3: .init(.official, [.freshStatus, .unlocked])],
                       readback: "autoSensorRaw"),
        // Captured from the official app on an ST3 Pro; Volt has no mapping. Needs the headlight on to light up.
        ScooterSetting(key: "ambient_light", label: "Ambient light", group: .lightsSound, kind: .ambient,
                       wire: .scalar(0x5e), rules: [ST3: .init(.official, [.freshStatus])],
                       readback: "ambientLightRaw"),
        // The XT5's ambient, logo and daytime lights: 0x6D [type, value], type 1 ambient, 2 logo, 3 daytime; Off, On
        // or Follow headlight. Read back raw at 0x70 bytes 10, 23 and 24 (byte 10 means other lights on other models).
        // The official app offers them on the XT5 Pro, Ultra and Max (VoltModelRules).
        ScooterSetting(key: "ambient_light_mode", label: "Ambient light", group: .lightsSound, kind: followChoices,
                       wire: .selector(0x6d, 1), rules: [:], readback: "ambientModeRaw"),
        ScooterSetting(key: "logo_light", label: "Logo light", group: .lightsSound, kind: followChoices,
                       wire: .selector(0x6d, 2), rules: [:], readback: "logoLightRaw"),
        ScooterSetting(key: "daytime_light", label: "Daytime running light", group: .lightsSound, kind: followChoices,
                       wire: .selector(0x6d, 3), rules: [:], readback: "daytimeLightRaw"),
    ] + lightControls("line", label: "Strip light", target: 4) + lightControls("star", label: "Star light", target: 5) + [
        ScooterSetting(key: "turn_sound", label: "Turn signal sound", group: .lightsSound, kind: .toggle, wire: .scalar(0x60),
                       rules: [UT5: .init(.confirmed, [.freshStatus]), ST3: .init(.confirmed, [.freshStatus, .unlocked])],
                       readback: "turnSoundRaw"),
        // Prompt sound: the beep for a settings change, 0x6C [0...4], read back at 0x70 byte 21. The official app
        // offers it on the UT5 Ultra and Ultra X; Volt has it as a lab experiment on most models. Refused (status 255)
        // on the owner's ST3 Pro, so not there.
        ScooterSetting(key: "prompt_tone", label: "Prompt sound", group: .lightsSound,
                       kind: .choice((0...4).map { .init("Sound \($0 + 1)", $0) }),
                       wire: .scalar(0x6c), rules: [:], readback: "promptToneRaw"),

        ScooterSetting(key: "display_units", label: "Display units", group: .preferences,
                       kind: .choice([.init("Miles / mph", 0), .init("Kilometers / km/h", 1)]), wire: .scalar(0x55),
                       rules: [UT5: .init(.confirmed, [.freshStatus]), ST3: .init(.confirmed, [.freshStatus])],
                       readback: "metricUnits"),
        ScooterSetting(key: "range_algorithm", label: "Range estimate", group: .preferences,
                       kind: .choice([.init("Theoretical", 0), .init("Actual riding", 1), .init("D-mode", 2),
                                      .init("Sport", 3), .init("Eco", 4)]),
                       wire: .scalar(0x56),
                       rules: [UT5: .init(.confirmed, [.freshStatus]),
                               // The ST3 Pro has no "actual riding" estimate (Volt's range_algorithm.oem).
                               ST3: .init(.confirmed, [.freshStatus],
                                          kind: .choice([.init("Theoretical", 0), .init("D-mode", 2),
                                                         .init("Sport", 3), .init("Eco", 4)]))],
                       readback: "rangeAlgorithmRaw"),
        // Not here on purpose: the PIN (its own guarded screen), release, firmware.
    ]

    private static let followChoices: SettingKind =
        .choice([.init("Off", 0), .init("On", 1), .init("Follow headlight", 2)])

    /// The UT5 MAX's strip (target 4) and star (target 5) lights, as the official app shows them: on/off, a mode,
    /// and a color for standard riding and one for Boost. 0x6D [target, slot, value]: slot 0 on/off, 1 mode
    /// (Always On, Sync with Headlight, Breathing), 2 standard color, 3 Boost color (0 ice blue, 1 red). Read back
    /// from 0x70: strip at byte 10 (bit 7 on, low bits mode) and byte 16 (low nibble standard color, high nibble
    /// Boost color); star at bytes 17 and 18 the same way. Volt verified them on the UT5 MAX (its keys line_* and
    /// star_*); our capture of the official app (Dec 2026) matches byte for byte.
    private static func lightControls(_ key: String, label: String, target: UInt8) -> [ScooterSetting] {
        let rule: [Int: ModelRule] = [UT5: .init(.confirmed, [.freshStatus])]
        let colors: SettingKind = .choice([.init("Ice blue", 0), .init("Red", 1)])
        return [
            ScooterSetting(key: "\(key)_light", label: label, group: .lightsSound, kind: .toggle,
                           wire: .light(0x6d, target: target, slot: 0), rules: rule, readback: "\(key)Light"),
            ScooterSetting(key: "\(key)_pattern", label: "\(label) mode", group: .lightsSound,
                           kind: .choice([.init("Always On", 0), .init("Sync with headlight", 1), .init("Breathing", 2)]),
                           wire: .light(0x6d, target: target, slot: 1), rules: rule, readback: "\(key)Pattern"),
            ScooterSetting(key: "\(key)_color", label: "\(label) color", group: .lightsSound, kind: colors,
                           wire: .light(0x6d, target: target, slot: 2), rules: rule, readback: "\(key)Color"),
            ScooterSetting(key: "\(key)_boost_color", label: "\(label) Boost color", group: .lightsSound, kind: colors,
                           wire: .light(0x6d, target: target, slot: 3), rules: rule, readback: "\(key)BoostColor"),
        ]
    }

    public static func setting(_ key: String) -> ScooterSetting? { all.first { $0.key == key } }

    /// Experiments we run that Volt has no mapping for on that model (ParityTests allows exactly these). None now.
    public static let unmappedExperiments: [String: Set<Int>] = [:]

    /// Controls the owner confirmed on his own scooter where Volt's export has no hardware confirmation yet
    /// (ST3 Pro, Dec 2026). ParityTests accepts `.confirmed` for exactly these.
    public static let confirmedOnOwnHardware: [String: Set<Int>] = [
        "lock": [ST3], "proximity_key": [ST3], "cruise_control": [ST3], "energy_recovery": [ST3], "start_speed": [ST3],
    ]

    /// Controls we took from our own captures of the official app, which Volt's export doesn't know at all.
    public static let fromOwnCaptures: Set<String> = ["ambient_light"]

    /// The controls offered for a model. Experimental ones only when asked for.
    public static func forModel(_ modelID: Int, includeExperimental: Bool = false) -> [ScooterSetting] {
        all.filter { s in
            guard let r = s.rule(for: modelID) else { return false }
            return includeExperimental || r.evidence != .experimental
        }
    }

    /// Whether the handlebar PIN (its own screen, not a settings row) is offered: only on models whose PIN command
    /// Volt knows (VoltModelRules.pinModels, which includes the owner's two).
    public static func offersPin(_ modelID: Int) -> Bool { VoltModelRules.pinModels.contains(modelID) }

    /// Whether the model has any experimental controls, i.e. whether the Experimental switch would change anything.
    public static func hasExperimental(_ modelID: Int) -> Bool {
        all.contains { $0.rule(for: modelID)?.evidence == .experimental }
    }

    public static func grouped(_ modelID: Int, includeExperimental: Bool = false) -> [(ScooterSetting.Group, [ScooterSetting])] {
        let order: [ScooterSetting.Group] = [.security, .ride, .battery, .lightsSound, .preferences]
        let settings = forModel(modelID, includeExperimental: includeExperimental)
        return order.compactMap { g in
            let items = settings.filter { $0.group == g }
            return items.isEmpty ? nil : (g, items)
        }
    }
}

/// Top speeds Cruisr offers (from Volt's per-model presets) that go past what NAVEE's own app offers for a
/// model. They stay available, but only after the rider acknowledges a warning, every time.
public enum TopSpeedAdvisory {
    /// The highest top speed (km/h) NAVEE's app offers for a model, where Cruisr's presets go higher.
    /// GT5 Max: NAVEE's app stops at 40 km/h and NAVEE publishes 25 mph; Volt's presets include 45
    /// (a tester confirmed the app's 40 limit, Dec 2026).
    static let officialMaxKmh: [Int: Int] = [25462: 40, 25463: 40]

    public static func officialMaxKmh(forModel id: Int) -> Int? { officialMaxKmh[id] }

    /// Whether setting `kmh` on model `id` needs the rider's acknowledgement first.
    public static func needsAcknowledgement(model id: Int, kmh: Int) -> Bool {
        guard let max = officialMaxKmh[id] else { return false }
        return kmh > max
    }
}
