// Maps a scooter's advertised model ID to a display name, ported from Volt's ModelRegistry name table.
// Names only — this does NOT decide which controls are safe to send (Volt derives that from the OEM app per
// model; we only read for now). The UT5 MAX advertises 25382 but Volt normalizes it to 2538 for drive-mode
// labelling, so `driveModeProduct` reproduces that normalization.

public struct ScooterModel: Equatable {
    public let id: Int          // advertised model ID (decimal, as AdvertisementParser returns it)
    public let name: String
    public let slug: String
    public init(id: Int, name: String, slug: String) { self.id = id; self.name = name; self.slug = slug }
}

public enum ModelCatalog {
    /// Advertised model ID → (name, slug). From Volt's ModelRegistry KNOWN table plus the UT5 MAX layer (25382).
    static let known: [Int: (String, String)] = [
        25382: ("UT5 MAX", "ut5max"),
        22131: ("N65i", "n65i"), 23452: ("ST3 Pro", "st3pro"), 25462: ("GT5 Max", "gt5max"),
        24182: ("GT3 Max", "gt3max"), 25852: ("UT5 Ultra X", "ut5ultrax"), 24162: ("XT5 Pro", "xt5pro"),
        26202: ("UT3 Max", "ut3max"), 26192: ("UT3 Pro", "ut3pro"), 25472: ("UT5 Ultra", "ut5ultra"),
        27452: ("NT3 Max", "nt3max"), 25431: ("NT5 Max", "nt5max"), 25432: ("NT5 Max", "nt5max"),
        26572: ("NT5 Max+", "nt5maxplus"), 26582: ("NT5 Ultra", "nt5ultra"), 24492: ("NT5 Ultra X", "nt5ultrax"),
        25292: ("XT5 Max", "xt5max"), 24432: ("XT5 Ultra", "xt5ultra"), 25092: ("N65i II", "n65iii"),
        25093: ("N65i II", "n65iii"), 24012: ("ST3", "st3"), 24412: ("ST5 Pro", "st5pro"),
        25172: ("ST5 Max", "st5max"), 24022: ("GT3", "gt3"), 24032: ("GT3 Pro", "gt3pro"),
        25452: ("GT5 Pro", "gt5pro"), 25463: ("GT5 Max", "gt5max"), 24422: ("G5", "g5"),
        25182: ("G5 Pro", "g5pro"), 25192: ("G5 Max", "g5max"), 25362: ("S2", "s2"), 26142: ("S2", "s2"),
        23221: ("S40", "s40"), 23222: ("S40", "s40"), 23341: ("S60", "s60"), 23342: ("S60", "s60"),
        23263: ("V3 Pro", "v3pro"), 23141: ("V25 Series", "v25series"), 23142: ("V25 Series", "v25series"),
        23271: ("V25 Pro Series", "v25proseries"), 23272: ("V25 Pro Series", "v25proseries"),
        24362: ("V25i Pro II", "v25iproii"), 23281: ("V40 Series", "v40series"), 23282: ("V40 Series", "v40series"),
        24372: ("V40i Pro II", "v40iproii"), 26232: ("V45i", "v45i"), 23291: ("V50i Pro", "v50ipro"),
        23292: ("V50i Pro", "v50ipro"), 24382: ("V50i Pro II", "v50iproii"), 23261: ("V60i Pro", "v60ipro"),
        23262: ("V60i Pro", "v60ipro"), 24172: ("EasyRide 20", "easyride20"), 24222: ("EasyRide 25 Pro", "easyride25pro"),
        26342: ("E20 Lite", "e20lite"), 25732: ("E25 Go", "e25go"), 26112: ("E45 Pro", "e45pro"),
        26122: ("E60 Pro", "e60pro"), 26432: ("E60 Pro", "e60pro"), 23531: ("P50", "p50"),
        25042: ("K100", "k100"), 25052: ("K100 Pro", "k100pro"), 25062: ("K100 Max", "k100max"),
    ]

    /// The model for an advertised ID, or nil when NAVEE hasn't been seen to use it (treat as "unidentified").
    public static func model(for advertisedID: Int) -> ScooterModel? {
        guard let (name, slug) = known[advertisedID] else { return nil }
        return ScooterModel(id: advertisedID, name: name, slug: slug)
    }

    /// Every model in the catalog, sorted by name, then ID (for demo mode's model picker).
    public static var allModels: [ScooterModel] {
        known.map { ScooterModel(id: $0.key, name: $0.value.0, slug: $0.value.1) }
            .sorted {
                let c = $0.name.localizedStandardCompare($1.name)
                return c == .orderedSame ? $0.id < $1.id : c == .orderedAscending
            }
    }

    /// Every model name in the catalog, once each, sorted (for "which scooter is this?" pickers).
    public static var allNames: [String] { Array(Set(known.values.map(\.0))).sorted() }

    /// A display name even for unknown IDs.
    public static func name(for advertisedID: Int) -> String {
        model(for: advertisedID)?.name ?? "Unknown model (\(advertisedID))"
    }

    /// Normalizes an advertised ID to the product number `DriveMode.label` expects, matching Volt's
    /// ModelRegistry.driveModeLabelProduct: UT5 MAX (25382) and UT5 Ultra X (25852) → 2538; ST3 Pro → 23452;
    /// GT5 Max, N65i, XT5 Pro and GT3 Max → 25462 (Walk 11, Drive 2, Sport 3); everything else → 0 (labels stay raw).
    public static func driveModeProduct(for advertisedID: Int) -> Int {
        switch advertisedID {
        case 25382, 25852: return 2538
        case 23452: return 23452
        case 25462, 22131, 24162, 24182: return 25462
        default: return 0
        }
    }

    /// Whether the settings read's byte 1 (0x70) is not the drive mode on this model (Volt's
    /// ModelRegistry.settingsByteIsAcceleration): the models the NAVEE app offers Eco/Turbo acceleration for carry
    /// it there (product prefixes 2345, 2714, 2509, and Volt's groups D and O), and the GT3 Max's stays at 3
    /// whatever the mode. On these the mode comes only from the motion report. Never the UT5 MAX.
    public static func settingsByteIsNotDriveMode(_ advertisedID: Int) -> Bool {
        let id = String(advertisedID)
        if id.hasPrefix("2538") { return false }
        let prefixes = ["2345", "2714", "2509",                          // acceleration
                        "2545", "2566", "2582", "2583", "2546", "2584",  // group D
                        "2619", "2620", "2646"]                          // group O
        return advertisedID == 24182 || prefixes.contains { id.hasPrefix($0) }
    }

    /// Whether this is one of the two models the owner has (used to tailor the default UI).
    public static func isOwnerModel(_ advertisedID: Int) -> Bool {
        advertisedID == 25382 || advertisedID == 23452
    }
}
