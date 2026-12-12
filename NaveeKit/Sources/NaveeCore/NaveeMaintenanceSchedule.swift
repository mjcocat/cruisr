import Foundation

/// NAVEE's recommended maintenance schedule, per model, from the "Scooter Maintenance Schedule (Recommended)"
/// table in each model's official user manual (service.naveetech.com/instruction-manual, read Dec 2026).
///
/// Every manual uses the same columns (every month, 3 months, 500 km / 6 months, 1000 km / 1 year,
/// 10000 km / 3 years) and ticks each check from its first interval onward, so a check's interval here is the
/// first column it's ticked in. All adult models share the same core rows; they differ in:
///  - a monthly tire pressure row (45–50 psi) on models with inner-tube tires (S40, S60, V25, V25i Pro, V40 Pro,
///    V40i, V60i Pro); the tubeless models (ST3, GT3, N65i II, K100) have none
///  - a disc brake caliper screw row (500 km / 6 months) on the ST3, ST3 Pro, V40 Pro and V40i
///  - how often to charge in storage: every 30 days on the V25 and V25i Pro, every 60 days on the others
///
/// Models with no full manual on NAVEE's site (only a quick guide: UT5 MAX, UT5 Ultra (X), GT5, G5, …) get the
/// shared core rows, marked as `basedOnOtherModels`.
public enum NaveeMaintenanceSchedule {
    public struct Item: Equatable {
        public let title: String
        public let everyKm: Double?
        public let everyDays: Int?
    }

    public struct Schedule: Equatable {
        public let items: [Item]
        /// Charge it this often while it's stored unused (NAVEE: fully charge before storing, then every N days).
        public let storageChargeDays: Int
        /// The manual the schedule comes from (a model name), or nil when it's NAVEE's schedule for its other
        /// models because this one has no full manual.
        public let manual: String?
        public var basedOnOtherModels: Bool { manual == nil }
    }

    // The rows every model's table has, in the manuals' order.
    static let treadWear = Item(title: "Check tires for cracks, deformation and wear", everyKm: 500, everyDays: 182)
    static let handlebarScrews = Item(title: "Tighten the handlebar-to-stem screws", everyKm: nil, everyDays: 91)
    static let controlScrews = Item(title: "Tighten the throttle and brake lever screws", everyKm: 1000, everyDays: 365)
    static let brakes = Item(title: "Check and adjust the brakes", everyKm: 500, everyDays: 182)
    static let charging = Item(title: "Check charging (charger light turns green when full)", everyKm: 500, everyDays: 182)
    static let steering = Item(title: "Check steering turns freely, 60° each way", everyKm: 1000, everyDays: 365)
    // Rows only some models have.
    static let tirePressure = Item(title: "Inflate tires to 45–50 psi", everyKm: nil, everyDays: 30)
    static let caliperScrews = Item(title: "Tighten the disc brake caliper screws", everyKm: 500, everyDays: 182)

    private struct Profile {
        let tubes: Bool        // inner-tube tires: monthly pressure check
        let caliper: Bool      // disc brake caliper screw row
        let storageDays: Int
        let manual: String
    }

    /// Catalog slug (ModelCatalog) → what its manual's table has.
    private static let profiles: [String: Profile] = [
        "st3": Profile(tubes: false, caliper: true, storageDays: 60, manual: "ST3"),
        "st3pro": Profile(tubes: false, caliper: true, storageDays: 60, manual: "ST3 Pro"),
        "gt3": Profile(tubes: false, caliper: false, storageDays: 60, manual: "GT3"),
        "gt3pro": Profile(tubes: false, caliper: false, storageDays: 60, manual: "GT3 Pro"),
        "gt3max": Profile(tubes: false, caliper: false, storageDays: 60, manual: "GT3 Max"),
        "n65iii": Profile(tubes: false, caliper: false, storageDays: 60, manual: "N65i II"),
        "k100": Profile(tubes: false, caliper: false, storageDays: 60, manual: "K100 series"),
        "k100pro": Profile(tubes: false, caliper: false, storageDays: 60, manual: "K100 series"),
        "k100max": Profile(tubes: false, caliper: false, storageDays: 60, manual: "K100 series"),
        "s40": Profile(tubes: true, caliper: false, storageDays: 60, manual: "S40"),
        "s60": Profile(tubes: true, caliper: false, storageDays: 60, manual: "S60"),
        "v25series": Profile(tubes: true, caliper: false, storageDays: 30, manual: "V25"),
        "v25proseries": Profile(tubes: true, caliper: false, storageDays: 30, manual: "V25i Pro"),
        "v40series": Profile(tubes: true, caliper: true, storageDays: 60, manual: "V40 Pro / V40i"),
        "v60ipro": Profile(tubes: true, caliper: false, storageDays: 60, manual: "V60i Pro"),
    ]

    /// The schedule for a model's catalog slug (`ModelCatalog.model(for:)?.slug`); nil or unknown slugs get the
    /// shared core.
    public static func schedule(forSlug slug: String?) -> Schedule {
        guard let slug, let p = profiles[slug] else {
            return Schedule(items: [treadWear, handlebarScrews, controlScrews, brakes, charging, steering],
                            storageChargeDays: 60, manual: nil)
        }
        var items: [Item] = []
        if p.tubes { items.append(tirePressure) }
        items += [treadWear, handlebarScrews, controlScrews]
        if p.caliper { items.append(caliperScrews) }
        items += [brakes, charging, steering]
        return Schedule(items: items, storageChargeDays: p.storageDays, manual: p.manual)
    }

    public static func schedule(forAdvertisedID id: Int) -> Schedule {
        schedule(forSlug: ModelCatalog.model(for: id)?.slug)
    }
}
