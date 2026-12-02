// Physics-based energy model for range prediction. Think of it as the scooter version of an EV's "energy
// app": instead of a fixed Wh/km, we compute the power needed to move rider + scooter through each piece of
// road (rolling resistance, aerodynamic drag incl. wind, climbing), recover some on descents, add accessory
// load, then multiply by a factor learned from the rider's own trips. Pure Swift, unit-tested on Linux.
//
// Calibration: with the default ST3 Pro profile and an 80 kg rider, this model reproduces ERideHero's
// independent ST3 Pro range tests (19.2 mi @ 19.8 mph, 29.7 mi @ 12.1 mph) to within ~5% — see
// EnergyModelTests. Everything else (headwinds, cold packs, hills, a heavier rider) is physics on top.

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// The mechanical/electrical constants for one scooter + rider. Defaults are per model; the rider's weight
/// is a user setting. The learned trip factor absorbs what these constants get wrong.
public struct VehicleProfile: Equatable, Codable {
    public var scooterKg: Double
    public var riderKg: Double
    /// Drag area (Cd × frontal area), m². A standing adult on a scooter is ~0.5–0.7.
    public var cdA: Double
    /// Rolling resistance coefficient. Small pneumatic/tubeless tires on city asphalt ≈ 0.012–0.018.
    public var crr: Double
    /// Battery → wheel efficiency when driving (controller + hub motor + pack I²R).
    public var driveEfficiency: Double
    /// Fraction of available descent energy that makes it back into the pack with regen on.
    public var regenEfficiency: Double
    /// Lights, controller and display idle draw, W.
    public var accessoryW: Double
    /// Extra energy for stop-and-go (accelerations, braking) in city riding, as a fraction.
    public var stopAndGoOverhead: Double
    /// Nameplate pack energy, Wh, and nominal voltage (13S = 46.8 V on both owner models).
    public var nominalPackWh: Double
    public var nominalVoltage: Double
    /// Usable fraction of nameplate (the BMS cuts off before the cells are truly empty).
    public var usableFraction: Double

    public init(scooterKg: Double, riderKg: Double = 80, cdA: Double = 0.6, crr: Double = 0.015,
                driveEfficiency: Double = 0.75, regenEfficiency: Double = 0.45, accessoryW: Double = 10,
                stopAndGoOverhead: Double = 0.08, nominalPackWh: Double, nominalVoltage: Double = 46.8,
                usableFraction: Double = 0.92) {
        self.scooterKg = scooterKg; self.riderKg = riderKg; self.cdA = cdA; self.crr = crr
        self.driveEfficiency = driveEfficiency; self.regenEfficiency = regenEfficiency
        self.accessoryW = accessoryW; self.stopAndGoOverhead = stopAndGoOverhead
        self.nominalPackWh = nominalPackWh; self.nominalVoltage = nominalVoltage
        self.usableFraction = usableFraction
    }

    public var totalMassKg: Double { scooterKg + riderKg }

    /// Manufacturer specs for the owner's two models (NAVEE spec sheets), a 600 Wh-class fallback otherwise.
    ///  - UT5 Max: 46.8 V 15.3 Ah 716 Wh (13s6p), ~34 kg, 12" off-road tubeless tires (a bit more rolling drag)
    ///  - ST3 Pro: 46.8 V 12.75 Ah 596.7 Wh (13s5p), ~25 kg, 10" tubeless tires
    public static func defaults(forModel advertisedID: Int, riderKg: Double = 80) -> VehicleProfile {
        switch advertisedID {
        case 25382: return VehicleProfile(scooterKg: 34, riderKg: riderKg, cdA: 0.62, crr: 0.017, nominalPackWh: 716)
        case 23452: return VehicleProfile(scooterKg: 25, riderKg: riderKg, nominalPackWh: 596.7)
        default: return VehicleProfile(scooterKg: 28, riderKg: riderKg, nominalPackWh: 600)
        }
    }

    /// Prefer what the scooter itself reports (rated Ah, as the BMS sees it) over the spec sheet.
    public func adjusted(ratedCapacityAh: Double?) -> VehicleProfile {
        guard let ah = ratedCapacityAh, ah > 2, ah < 60 else { return self }
        var p = self
        p.nominalPackWh = ah * nominalVoltage
        return p
    }
}

/// Weather along the route. Wind is the one that bites on a scooter: drag goes with airspeed squared.
public struct RideWeather: Equatable, Codable {
    public var airTempC: Double
    /// Wind speed at rider height, m/s (10 m forecast winds are ~1.5× stronger; scale before passing in).
    public var windSpeedMs: Double
    /// Meteorological convention: the direction the wind blows FROM, degrees true.
    public var windFromDeg: Double

    public init(airTempC: Double = 15, windSpeedMs: Double = 0, windFromDeg: Double = 0) {
        self.airTempC = airTempC; self.windSpeedMs = windSpeedMs; self.windFromDeg = windFromDeg
    }

    public static let calm = RideWeather()

    /// Air density from temperature (sea-level pressure), kg/m³. Cold air is ~10% denser than summer air.
    public var airDensity: Double { 101_325 / (287.05 * (airTempC + 273.15)) }

    /// Headwind component (positive = into the rider's face) for a given direction of travel.
    public func headwind(travelBearingDeg: Double) -> Double {
        windSpeedMs * cos((windFromDeg - travelBearingDeg) * .pi / 180)
    }
}

/// The pack as it is right now.
public struct PackState: Equatable {
    public var percent: Double
    public var healthPercent: Double?
    public var temperatureC: Double?
    public init(percent: Double, healthPercent: Double? = nil, temperatureC: Double? = nil) {
        self.percent = percent; self.healthPercent = healthPercent; self.temperatureC = temperatureC
    }
    public init?(_ r: Readings) {
        guard let p = r.batteryPercent else { return nil }
        self.init(percent: Double(p), healthPercent: r.batteryHealthPercent.map(Double.init), temperatureC: r.temperature)
    }
}

public struct EnergyModel {
    public var profile: VehicleProfile
    /// Learned multiplier (actual ÷ modelled) from this rider's past trips. 1.0 = physics is spot on.
    public var learnedFactor: Double

    public init(profile: VehicleProfile, learnedFactor: Double = 1.0) {
        self.profile = profile; self.learnedFactor = learnedFactor
    }

    static let g = 9.81

    /// Usable Wh in a full (100%) pack at this temperature and health. Li-ion loses available energy in the
    /// cold (higher internal resistance → earlier low-voltage cutoff): ~0.8%/°C below 20 °C, floored at 65%.
    public func fullPackUsableWh(_ pack: PackState) -> Double {
        let health = min(1, max(0.5, (pack.healthPercent ?? 100) / 100))
        return profile.nominalPackWh * profile.usableFraction * health * Self.temperatureFactor(pack.temperatureC)
    }

    public static func temperatureFactor(_ tempC: Double?) -> Double {
        guard let t = tempC, t < 20 else { return 1 }
        return max(0.65, 1 - 0.008 * (20 - t))
    }

    /// Energy now available above a reserve, Wh. Can be negative if already inside the reserve.
    public func availableWh(_ pack: PackState, reservePercent: Double) -> Double {
        (pack.percent - reservePercent) / 100 * fullPackUsableWh(pack)
    }

    /// Battery energy (Wh, signed: negative = net regen) to cover one stretch of road at a steady speed,
    /// BEFORE the learned factor. `bearingDeg` is the direction of travel (for wind).
    public func physicsWh(lengthM: Double, climbM: Double, speedKmh: Double, bearingDeg: Double?,
                          weather: RideWeather) -> Double {
        guard lengthM > 0 else { return 0 }
        let v = max(1.0, speedKmh / 3.6)
        let m = profile.totalMassKg
        let air = v + (bearingDeg.map { weather.headwind(travelBearingDeg: $0) } ?? 0)
        let fRoll = profile.crr * m * Self.g
        let fAero = 0.5 * weather.airDensity * profile.cdA * air * abs(air)
        let flatJ = (fRoll + fAero) * lengthM
        let climbJ = m * Self.g * climbM
        let wheelJ = flatJ + climbJ
        // Driving costs more than the wheel needs; coasting downhill gives some back (only the part beyond
        // what's being spent on drag/rolling — you can't regen energy you're already using to move).
        var batteryJ = wheelJ > 0 ? wheelJ / profile.driveEfficiency * (1 + profile.stopAndGoOverhead)
                                  : wheelJ * profile.regenEfficiency
        batteryJ += profile.accessoryW * lengthM / v
        return batteryJ / 3600
    }

    /// Same, with the rider's learned factor applied to the positive (consumption) part.
    public func predictedWh(lengthM: Double, climbM: Double, speedKmh: Double, bearingDeg: Double?,
                            weather: RideWeather) -> Double {
        let wh = physicsWh(lengthM: lengthM, climbM: climbM, speedKmh: speedKmh, bearingDeg: bearingDeg, weather: weather)
        return wh > 0 ? wh * learnedFactor : wh
    }

    /// Flat-road, still-air consumption, Wh/km — handy for "range on a full charge" style displays.
    public func flatWhPerKm(speedKmh: Double, weather: RideWeather = .calm) -> Double {
        predictedWh(lengthM: 1000, climbM: 0, speedKmh: speedKmh, bearingDeg: nil, weather: weather)
    }
}
