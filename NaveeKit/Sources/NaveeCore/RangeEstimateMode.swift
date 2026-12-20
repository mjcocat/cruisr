// The scooter's "Range estimate" preference (0x56, read back at 0x70 byte 6) applied to Cruisr's own range
// model, so the Map tab's range moves when the rider changes it, the same way the dash figure does.

public enum RangeEstimateMode: Int, CaseIterable, Equatable, Codable {
    case theoretical = 0, actualRiding = 1, dMode = 2, sport = 3, eco = 4

    /// Typical cruising speeds for the drive-mode estimates, km/h. Sport uses the scooter's top-speed
    /// setting when it's known (riders average a little under it), otherwise this.
    public static let ecoKmh = 15.0
    public static let dModeKmh = 22.0
    public static let sportFallbackKmh = 30.0
    static let sportShareOfTopSpeed = 0.9

    /// The scooter's raw value; nil or unknown (never read yet) plans the way Cruisr always has: from the
    /// rider's own riding.
    public init(raw: Int?) {
        self = raw.flatMap(RangeEstimateMode.init(rawValue:)) ?? .actualRiding
    }

    /// Theoretical is the spec-sheet physics alone; every other estimate keeps what the rider's past trips
    /// taught the model.
    public func learnedFactor(_ learned: Double) -> Double {
        self == .theoretical ? 1.0 : learned
    }

    /// The speed to plan at. Theoretical and Actual riding use the rider's cruising speed from Range settings;
    /// the drive-mode estimates assume riding in that mode.
    public func cruiseKmh(riderCruiseKmh: Double, topSpeedSettingKmh: Int?) -> Double {
        switch self {
        case .theoretical, .actualRiding: return riderCruiseKmh
        case .eco: return Self.ecoKmh
        case .dMode: return Self.dModeKmh
        case .sport:
            if let top = topSpeedSettingKmh, (15...80).contains(top) { return Double(top) * Self.sportShareOfTopSpeed }
            return Self.sportFallbackKmh
        }
    }

    /// Whether this estimate replaces the rider's cruising speed.
    public var setsSpeed: Bool { self == .eco || self == .dMode || self == .sport }

    public var label: String {
        switch self {
        case .theoretical: return "Theoretical"
        case .actualRiding: return "Actual riding"
        case .dMode: return "D-mode"
        case .sport: return "Sport"
        case .eco: return "Eco"
        }
    }
}
