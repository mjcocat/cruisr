import Foundation

/// Decides when to say "charged to 80%" or "battery low". One charge alert per charge (a charge ends after three
/// minutes without charging), and one low alert per discharge until the battery is back above the level plus a
/// margin, so a reading wobbling around the line doesn't repeat it.
public struct BatteryAlertTracker: Equatable {
    public enum Alert: Equatable { case charged(Int), low(Int) }

    public var chargeLevel: Int?      // nil = off; 100 counts 99% too (many chargers stop there)
    public var lowLevel: Int?         // nil = off

    private var chargeAlerted = false
    private var inCharge = false
    private var notChargingSince: TimeInterval?
    private var firstChargePct: Int?
    private var lowAlerted = false
    private var lastPct: Int?

    public static let chargeChoices = Array(stride(from: 50, through: 100, by: 5))
    public static let lowChoices = [10, 15, 20, 25, 30]

    public init(chargeLevel: Int?, lowLevel: Int?) {
        self.chargeLevel = chargeLevel
        self.lowLevel = lowLevel
    }

    public mutating func update(percent: Int, charging: Bool, at t: TimeInterval) -> Alert? {
        defer { lastPct = percent }
        if let level = lowLevel, lowAlerted, percent > level + 5 { lowAlerted = false }
        if charging {
            if let since = notChargingSince, t - since > 180 { endCharge() }
            notChargingSince = nil
            if !inCharge { inCharge = true; firstChargePct = percent }
            if let level = chargeLevel, !chargeAlerted {
                let target = level >= 100 ? 99 : level
                // A charge first seen already past the level doesn't alert.
                if percent >= target, (firstChargePct ?? percent) < target {
                    chargeAlerted = true
                    return .charged(level)
                }
            }
            return nil
        }
        if notChargingSince == nil { notChargingSince = t }
        if let since = notChargingSince, t - since > 180 { endCharge() }
        if let level = lowLevel, !lowAlerted, percent <= level, let prev = lastPct, prev > level {
            lowAlerted = true
            return .low(level)
        }
        return nil
    }

    private mutating func endCharge() {
        chargeAlerted = false
        inCharge = false
        firstChargePct = nil
    }
}
