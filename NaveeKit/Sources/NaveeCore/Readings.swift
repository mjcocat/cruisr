// Read-only telemetry decoding, ported from Volt's Telemetry.java (the subset a first app needs: battery,
// ride, core settings, firmware, serial). Offsets match the OEM payload AFTER the response-status byte.
// A short or rejected reply never invents zero readings.

public struct Readings: Equatable {
    // Battery
    public var batteryPercent: Int?
    public var voltage: Double?         // V
    public var current: Double?         // A, signed (negative = charging draw per OEM sign-magnitude)
    public var power: Double?           // W, same-frame V*A
    public var temperature: Double?     // °C, signed
    public var batteryHealthPercent: Int?
    public var chargingStateRaw: Int?
    public var chargeCycles: Int?
    public var ratedCapacityAh: Double?

    // Ride
    public var speedKmh: Double?
    public var remainingRangeKm: Double?
    public var tripKm: Double?
    public var tripMinutes: Int?
    public var maxSpeedKmh: Double?
    public var avgSpeedKmh: Double?
    public var odometerKm: Double?
    public var drivingModeRaw: Int?

    // Settings / security
    public var locked: Bool?
    public var metricUnits: Bool?
    public var chargeLimitPercent: Int?
    /// Scheduled charging on/off (0x70 byte 33).
    public var timedChargingRaw: Int?
    /// The scheduled charge start, as the scooter's local seconds (0x70 bytes 27–30, big-endian). 0 = not set.
    public var chargeStartLocal: Int?
    public var proximityKeyRaw: Int?
    // Additional settings read back from the 0x70 frame (raw values; the Settings catalog maps them to labels).
    public var cruiseControlRaw: Int?
    public var tractionControlRaw: Int?
    public var energyRecoveryRaw: Int?
    public var turnSoundRaw: Int?
    public var rangeAlgorithmRaw: Int?
    public var maxSpeedRaw: Int?
    /// Acceleration (Eco 3, Turbo 5), on models whose 0x70 byte 1 is that setting rather than the drive mode.
    public var accelerationRaw: Int?
    /// How long a locked scooter stays on before switching itself off: 1 = 6 h, 2 = 12 h, 3 = 24 h (0x70 byte 34).
    public var lockExpiryRaw: Int?
    public var tailLightRaw: Int?
    public var autoSensorRaw: Int?
    public var startSpeedRaw: Int?
    /// Ambient light: 0 when off, else the style code 1...15 (AmbientLight).
    public var ambientLightRaw: Int?
    /// The ambient style the scooter holds, even while the light is off.
    public var ambientStyleRaw: Int?
    /// Byte 10 of the status reply, raw. On the UT5 MAX it's the strip light (bit 7 on, low bits the mode) and its colors (byte 16: low nibble
    /// standard, high nibble Boost). Byte 10 is the ST3 Pro's ambient light in another layout, so these are kept raw
    /// and only read through the strip light's controls.
    public var stripLightByte: Int?
    public var stripColorByte: Int?
    /// UT5 MAX star light, the same layout at bytes 17 and 18.
    public var starLightByte: Int?
    public var starColorByte: Int?
    /// Hill assist bits (0x70 byte 37): bit 0 walk assist, bit 1 power assist, bit 2 hill descent control.
    public var hillAssistBits: Int?
    /// Low battery mode (0x70 byte 32).
    public var lowPowerRaw: Int?
    /// Settings other models report (Volt's offsets): prompt sound (byte 21), logo light (23), daytime light (24),
    /// dual motor (26), long range mode (38), overspeed control (39).
    public var promptToneRaw: Int?
    public var logoLightRaw: Int?
    public var daytimeLightRaw: Int?
    public var dualDriveRaw: Int?
    public var longRangeRaw: Int?
    public var overspeedRaw: Int?
    /// Handlebar PIN state from an explicit 0x7A read. The digits are never kept here.
    public var pinEnabled: Bool?
    /// True when the scooter holds four valid digits (a PIN has been set at some point).
    public var pinConfigured: Bool?

    /// Current value for a setting key, for the control UI (nil if not reported). Mirrors Settings.readback.
    public func value(forReadback key: String?) -> Int? {
        switch key {
        case "locked": return locked.map { $0 ? 1 : 0 }
        case "metricUnits": return metricUnits.map { $0 ? 1 : 0 }
        case "chargeLimitPercent": return chargeLimitPercent
        case "timedChargingRaw": return timedChargingRaw
        case "chargeStartLocal": return chargeStartLocal
        case "proximityKeyRaw": return proximityKeyRaw
        case "cruiseControlRaw": return cruiseControlRaw
        case "tractionControlRaw": return tractionControlRaw
        case "energyRecoveryRaw": return energyRecoveryRaw
        case "turnSoundRaw": return turnSoundRaw
        case "rangeAlgorithmRaw": return rangeAlgorithmRaw
        case "maxSpeedRaw": return maxSpeedRaw
        case "accelerationRaw": return accelerationRaw
        case "lockExpiryRaw": return lockExpiryRaw
        case "tailLightRaw": return tailLightRaw
        case "autoSensorRaw": return autoSensorRaw
        case "startSpeedRaw": return startSpeedRaw
        case "ambientLightRaw": return ambientLightRaw
        case "lowPowerRaw": return lowPowerRaw
        case "promptToneRaw": return promptToneRaw
        case "logoLightRaw": return logoLightRaw
        case "daytimeLightRaw": return daytimeLightRaw
        case "dualDriveRaw": return dualDriveRaw
        case "longRangeRaw": return longRangeRaw
        case "overspeedRaw": return overspeedRaw
        case "ambientModeRaw": return stripLightByte   // the XT5's ambient light: byte 10 raw (0 off, 1 on, 2 follow)
        case "walkAssist": return hillAssistBits.map { $0 & 0x01 }
        case "powerAssist": return hillAssistBits.map { ($0 >> 1) & 0x01 }
        case "hillDescent": return hillAssistBits.map { ($0 >> 2) & 0x01 }
        case "lineLight": return stripLightByte.map { ($0 >> 7) & 0x01 }
        case "linePattern": return stripLightByte.map { $0 & 0x7F }
        case "lineColor": return stripColorByte.map { $0 & 0x0F }
        case "lineBoostColor": return stripColorByte.map { ($0 >> 4) & 0x0F }
        case "starLight": return starLightByte.map { ($0 >> 7) & 0x01 }
        case "starPattern": return starLightByte.map { $0 & 0x7F }
        case "starColor": return starColorByte.map { $0 & 0x0F }
        case "starBoostColor": return starColorByte.map { ($0 >> 4) & 0x0F }
        default: return nil
        }
    }

    // Device
    public var serial: String?
    public var meterVersion: String?
    public var controllerVersion: String?
    public var batteryVersion: String?

    public init() {}
}

/// Accumulates readings across replies, honoring freshness like Volt (an older sample never overwrites a
/// newer one; sign states correct current/temperature without re-aging them).
public final class ReadingStore {
    public private(set) var readings = Readings()

    // Freshness and sign bookkeeping.
    private var updated: [String: Int64] = [:]
    private var rawVoltage: UInt64?
    private var rawCurrent: UInt64?
    private var rawTemperature: UInt64?
    private var voltageMs: Int64 = -1, currentMs: Int64 = -1, temperatureMs: Int64 = -1
    private var voltageBatch: Int64 = -1, currentBatch: Int64 = -1, electricalBatch: Int64 = 0
    private var currentSign: Int?
    private var temperatureSign: Int?
    private var homeMode = false
    /// Set by the session from the model: on the ST3 Pro (and the models OEM 2.1.9 offers Eco/Turbo for) the
    /// settings read's byte 1 is the acceleration setting, never the drive mode (Volt's
    /// ModelRegistry.settingsByteIsAcceleration). Kept across `reset()`; it describes the model, not a reading.
    public var settingsByteIsAcceleration = false

    public init() {}

    public func reset() {
        readings = Readings()
        updated.removeAll()
        rawVoltage = nil; rawCurrent = nil; rawTemperature = nil
        voltageMs = -1; currentMs = -1; temperatureMs = -1
        voltageBatch = -1; currentBatch = -1; electricalBatch = 0
        currentSign = nil; temperatureSign = nil; homeMode = false
    }

    /// Accept a parsed frame. `nowMs` is a monotonic clock (any consistent millisecond counter).
    public func accept(_ frame: NaveeProtocol.Frame, nowMs: Int64) {
        guard frame.status == 0 else { return }
        let d = frame.payload
        switch frame.cmd {
        case Command.readVehicle: settings(d, nowMs)
        case Command.readBattery: battery(d, nowMs)
        case Command.readFirmware: firmware(d, nowMs)
        case Command.readSerial: serial(d, nowMs)
        case Command.readPin: pinState(d, nowMs)
        case Command.readBatteryExtra: signStates(d, nowMs)
        case Command.pushHome: home(d, nowMs)
        case Command.pushRideV0: ride(d, expanded: false, nowMs)
        case Command.pushRideV1: ride(d, expanded: true, nowMs)
        default: break
        }
    }

    // MARK: helpers

    private func has(_ d: [UInt8], _ off: Int, _ len: Int) -> Bool { off >= 0 && len > 0 && off + len <= d.count }

    private func unsigned(_ d: [UInt8], _ off: Int, _ len: Int, bigEndian: Bool) -> UInt64 {
        var r: UInt64 = 0
        for i in 0..<len {
            let idx = bigEndian ? off + i : off + len - 1 - i
            r = (r << 8) | UInt64(d[idx])
        }
        return r
    }

    private func signedMagnitude(_ raw: UInt64, _ signBit: UInt64, _ separate: Int?) -> Double {
        let magnitude = Double(raw & (signBit - 1))
        let negative = (raw & signBit) != 0 || separate == 1
        return negative ? -magnitude : magnitude
    }

    /// Set a field if this sample is at least as fresh as the stored one.
    private func fresh(_ key: String, _ nowMs: Int64) -> Bool {
        if let prev = updated[key], prev > nowMs { return false }
        updated[key] = nowMs
        return true
    }

    // MARK: decoders

    private func settings(_ d: [UInt8], _ t: Int64) {
        if has(d, 2, 1), fresh("locked", t) { readings.locked = d[2] != 0 }
        if has(d, 7, 1), fresh("units", t) { readings.metricUnits = d[7] == 1 ? true : (d[7] == 0 ? false : nil) }
        if settingsByteIsAcceleration {
            if has(d, 1, 1), d[1] == 3 || d[1] == 5, fresh("acceleration", t) { readings.accelerationRaw = Int(d[1]) }
        } else if !homeMode, has(d, 1, 1), fresh("mode", t) { readings.drivingModeRaw = Int(d[1]) }
        if has(d, 31, 1), d[31] <= 100, fresh("chargeLimit", t) { readings.chargeLimitPercent = Int(d[31]) }
        if has(d, 33, 1), d[33] <= 1, fresh("timedCharging", t) { readings.timedChargingRaw = Int(d[33]) }
        if has(d, 27, 4), fresh("chargeStart", t) {
            let v = Int(d[27]) << 24 | Int(d[28]) << 16 | Int(d[29]) << 8 | Int(d[30])
            readings.chargeStartLocal = v == 0 ? nil : v
        }
        if has(d, 13, 1), fresh("proximity", t) { readings.proximityKeyRaw = Int(d[13] & 0x01) }   // bit 0 (Volt)
        if has(d, 4, 1), fresh("tailLight", t) { readings.tailLightRaw = Int(d[4]) }
        if has(d, 8, 1), fresh("autoSensor", t) { readings.autoSensorRaw = Int(d[8]) }
        if has(d, 10, 1), fresh("ambient", t) {
            readings.ambientStyleRaw = Int(d[10] & 0x0F)
            readings.ambientLightRaw = (d[10] & 0x10) != 0 ? Int(d[10] & 0x0F) : 0
        }
        if has(d, 19, 1), d[19] <= 5, fresh("startSpeed", t) { readings.startSpeedRaw = Int(d[19]) }
        // Additional settings at Volt's 0x70 offsets (value byte sits at d[payloadOffset]).
        if has(d, 3, 1), fresh("cruise", t) { readings.cruiseControlRaw = Int(d[3]) }
        if has(d, 5, 1), fresh("ers", t) { readings.energyRecoveryRaw = Int(d[5]) }
        if has(d, 6, 1), fresh("rangeAlgo", t) { readings.rangeAlgorithmRaw = Int(d[6]) }
        if has(d, 11, 1), fresh("tcs", t) { readings.tractionControlRaw = Int(d[11]) }
        if has(d, 12, 1), fresh("turnSound", t) { readings.turnSoundRaw = Int(d[12]) }
        if has(d, 25, 1), fresh("maxSpeed", t) { readings.maxSpeedRaw = Int(d[25]) }
        if has(d, 34, 1), (1...3).contains(d[34]), fresh("lockExpiry", t) { readings.lockExpiryRaw = Int(d[34]) }
        // UT5 MAX lights and assists (Volt's ScooterCommands offsets and masks; matches our capture, Dec 2026).
        if has(d, 10, 1), fresh("stripLight", t) { readings.stripLightByte = Int(d[10]) }
        if has(d, 16, 1), fresh("stripColor", t) { readings.stripColorByte = Int(d[16]) }
        if has(d, 17, 1), fresh("starLight", t) { readings.starLightByte = Int(d[17]) }
        if has(d, 18, 1), fresh("starColor", t) { readings.starColorByte = Int(d[18]) }
        if has(d, 32, 1), d[32] <= 1, fresh("lowPower", t) { readings.lowPowerRaw = Int(d[32]) }
        if has(d, 37, 1), fresh("hillAssist", t) { readings.hillAssistBits = Int(d[37]) }
        if has(d, 21, 1), fresh("promptTone", t) { readings.promptToneRaw = Int(d[21]) }
        if has(d, 23, 1), fresh("logoLight", t) { readings.logoLightRaw = Int(d[23]) }
        if has(d, 24, 1), fresh("daytimeLight", t) { readings.daytimeLightRaw = Int(d[24]) }
        if has(d, 26, 1), fresh("dualDrive", t) { readings.dualDriveRaw = Int(d[26]) }
        if has(d, 38, 1), fresh("longRange", t) { readings.longRangeRaw = Int(d[38]) }
        if has(d, 39, 1), fresh("overspeed", t) { readings.overspeedRaw = Int(d[39]) }
    }

    private func battery(_ d: [UInt8], _ t: Int64) {
        if has(d, 1, 1), d[1] <= 100, fresh("soc", t) { readings.batteryPercent = Int(d[1]) }
        electrical(d, voltageOffset: 2, currentOffset: 6, zeroMeansUnavailable: false, t)
        if has(d, 10, 1), d[10] <= 100, fresh("health", t) { readings.batteryHealthPercent = Int(d[10]) }
        if has(d, 11, 1), t >= temperatureMs { rawTemperature = UInt64(d[11]); temperatureMs = t; refreshSigned(t) }
        if has(d, 12, 1), fresh("chargingState", t) { readings.chargingStateRaw = Int(d[12]) }
        if has(d, 13, 2), fresh("cycles", t) { readings.chargeCycles = Int(unsigned(d, 13, 2, bigEndian: false)) }
        if has(d, 23, 2), fresh("rated", t) { readings.ratedCapacityAh = Double(unsigned(d, 23, 2, bigEndian: true)) / 100.0 }
    }

    private func electrical(_ d: [UInt8], voltageOffset: Int, currentOffset: Int, zeroMeansUnavailable: Bool, _ t: Int64) {
        electricalBatch += 1
        let batch = electricalBatch
        if has(d, voltageOffset, 4), t >= voltageMs {
            let v = unsigned(d, voltageOffset, 4, bigEndian: false)
            if !zeroMeansUnavailable || v != 0 {
                rawVoltage = v; voltageMs = t; voltageBatch = batch
                readings.voltage = Double(v) / 1000.0
            }
        }
        if has(d, currentOffset, 4), t >= currentMs {
            let c = unsigned(d, currentOffset, 4, bigEndian: false)
            let voltageSupplied = has(d, voltageOffset, 4) && unsigned(d, voltageOffset, 4, bigEndian: false) != 0
            if !zeroMeansUnavailable || voltageSupplied || c != 0 {
                rawCurrent = c; currentMs = t; currentBatch = batch
            }
        }
        refreshSigned(t)
    }

    private func refreshSigned(_ t: Int64) {
        if let rc = rawCurrent {
            let amps = signedMagnitude(rc, 0x8000_0000, currentSign) / 1000.0
            readings.current = amps
            if let rv = rawVoltage, voltageBatch == currentBatch {
                readings.power = Double(rv) / 1000.0 * amps
            }
        }
        if let rt = rawTemperature {
            readings.temperature = signedMagnitude(rt, 0x80, temperatureSign)
        }
    }

    private func signStates(_ d: [UInt8], _ t: Int64) {
        if has(d, 0, 1), d[0] <= 1 { temperatureSign = Int(d[0]) }
        if has(d, 1, 1), d[1] <= 1 { currentSign = Int(d[1]) }
        refreshSigned(t)
    }

    private func home(_ d: [UInt8], _ t: Int64) {
        if has(d, 1, 1) { homeMode = true; if fresh("mode", t) { readings.drivingModeRaw = Int(d[1]) } }
        if has(d, 2, 1), d[2] <= 100, fresh("soc", t) { readings.batteryPercent = Int(d[2]) }
        if has(d, 6, 1), fresh("range", t) { readings.remainingRangeKm = Double(d[6]) }
        if has(d, 7, 1), d[7] > 0, fresh("locked", t) { readings.locked = (Int(d[7]) - 1) != 0 }
        electrical(d, voltageOffset: 8, currentOffset: 12, zeroMeansUnavailable: true, t)
    }

    private func ride(_ d: [UInt8], expanded: Bool, _ t: Int64) {
        if has(d, 0, 1), d[0] <= 100, fresh("soc", t) { readings.batteryPercent = Int(d[0]) }
        if expanded {
            measure(d, 2, 2, 10, "speed", t) { self.readings.speedKmh = $0 }
            if has(d, 4, 1), fresh("range", t) { readings.remainingRangeKm = Double(d[4]) }
            measure(d, 5, 2, 10, "trip", t) { self.readings.tripKm = $0 }
            if has(d, 7, 1), fresh("tripMin", t) { readings.tripMinutes = Int(d[7]) }
            measure(d, 8, 2, 10, "max", t) { self.readings.maxSpeedKmh = $0 }
            measure(d, 10, 2, 10, "avg", t) { self.readings.avgSpeedKmh = $0 }
            if has(d, 14, 4), unsigned(d, 14, 4, bigEndian: false) > 0 {
                measure(d, 14, 4, 10, "odo", t) { self.readings.odometerKm = $0 }
            } else {
                measure(d, 12, 2, 10, "odo", t) { self.readings.odometerKm = $0 }
            }
        } else {
            measure(d, 2, 1, 1, "speed", t) { self.readings.speedKmh = $0 }
            if has(d, 3, 1), fresh("range", t) { readings.remainingRangeKm = Double(d[3]) }
            measure(d, 4, 1, 1, "trip", t) { self.readings.tripKm = $0 }
            if has(d, 5, 1), fresh("tripMin", t) { readings.tripMinutes = Int(d[5]) }
            measure(d, 6, 1, 1, "max", t) { self.readings.maxSpeedKmh = $0 }
            measure(d, 7, 1, 1, "avg", t) { self.readings.avgSpeedKmh = $0 }
            measure(d, 8, 1, 1, "odo", t) { self.readings.odometerKm = $0 }
        }
    }

    private func measure(_ d: [UInt8], _ off: Int, _ len: Int, _ divisor: Double, _ key: String, _ t: Int64, _ set: (Double) -> Void) {
        guard has(d, off, len), fresh(key, t) else { return }
        set(Double(unsigned(d, off, len, bigEndian: false)) / divisor)
    }

    private func serial(_ d: [UInt8], _ t: Int64) {
        guard d.count > 0, fresh("serial", t) else { return }
        let slice = Array(d.prefix(17)).prefix { $0 != 0 }
        let text = String(decoding: slice, as: UTF8.self)
        if !text.isEmpty { readings.serial = text }
    }

    /// 0x7A reply: [enabled 0/1][d][d][d][d]. Keeps only whether a PIN is on and whether one is set — never the
    /// digits (Volt's parsePin does the same).
    private func pinState(_ d: [UInt8], _ t: Int64) {
        guard let state = PinState(payload: d), fresh("pin", t) else { return }
        readings.pinEnabled = state.enabled
        readings.pinConfigured = state.configured
    }

    private func firmware(_ d: [UInt8], _ t: Int64) {
        let names = ["meter", "controller", "battery"]
        for (i, name) in names.enumerated() {
            guard has(d, i * 4, 4), fresh("fw-\(name)", t) else { continue }
            let parts = (0..<4).map { String(d[i * 4 + $0]) }
            let value = parts.joined(separator: ".")
            switch name {
            case "meter": readings.meterVersion = value
            case "controller": readings.controllerVersion = value
            default: readings.batteryVersion = value
            }
        }
    }
}

/// UT5 MAX / ST3 Pro drive-mode names, from Volt. Other models reuse these byte codes differently, so names
/// are strictly per model ID and must never be used to infer which command changes a mode.
public enum DriveMode {
    public static func label(productID: Int, code: Int?) -> String {
        guard let code = code else { return "—" }
        switch productID {
        case 2538:  // UT5 MAX
            if code == 11 { return "WALK" }; if code == 2 { return "ECO" }; if code == 3 { return "SPORT" }
        case 23452: // ST3 Pro
            if code == 11 { return "WALK" }; if code == 2 { return "DRIVE" }; if code == 3 { return "SPORT" }
        case 25462: // GT5 Max owner report (Volt); also the GT3 Max, XT5 Pro and N65i. Its Sport sometimes reads 5.
            if code == 11 { return "WALK" }; if code == 2 { return "DRIVE" }; if code == 3 || code == 5 { return "SPORT" }
        default: break
        }
        return "\(code) (raw)"
    }
}

/// A parsed 0x7A (handlebar PIN) reply payload (after the status byte). Shape from Volt's parsePin.
public struct PinState: Equatable {
    public let enabled: Bool
    public let configured: Bool
    /// The four digits, only when `configured`. Callers must not store or log these.
    public let digits: [Int]?

    public init?(payload d: [UInt8]) {
        guard d.count == 5, d[0] <= 1 else { return nil }
        enabled = d[0] == 1
        configured = d[1...4].allSatisfy { $0 < 10 }
        digits = configured ? d[1...4].map(Int.init) : nil
    }
}
