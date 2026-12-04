import Foundation
import AppIntents

/// Shared between the app and the widget extension through the App Group: the last state the app saw, for
/// widgets and Control Center (they can't talk to the scooter themselves), and the actions controls trigger.
enum CruisrShared {
    static let appGroup = "group.com.mjcocat.naveeios"
    static var defaults: UserDefaults { UserDefaults(suiteName: appGroup) ?? .standard }
}

/// What the widgets show. Written by the app whenever readings change (throttled), read by the widgets.
struct ScooterSnapshot: Codable, Equatable {
    var name: String
    var batteryPercent: Int?
    var rangeKm: Double?
    var metric: Bool
    var locked: Bool?
    var charging: Bool
    var connected: Bool
    var updated: Date

    private static let key = "scooterSnapshot.v1"

    static func load() -> ScooterSnapshot? {
        guard let data = CruisrShared.defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ScooterSnapshot.self, from: data)
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { CruisrShared.defaults.set(data, forKey: Self.key) }
    }

    /// "14 mi" / "23 km".
    var rangeText: String? {
        guard let km = rangeKm else { return nil }
        return metric ? "\(Int(km.rounded())) km" : "\(Int((km * 0.621371192).rounded())) mi"
    }

    static let placeholder = ScooterSnapshot(name: "ST3 Pro", batteryPercent: 78, rangeKm: 38, metric: false,
                                            locked: true, charging: false, connected: false, updated: Date())
}

/// The scooter actions the app performs for Siri, Shortcuts and Control Center. The app registers the handler at
/// launch; in the widget extension it's nil, which is why the control intents open the app to run.
enum ScooterActions {
    enum Action { case lock, unlock }
    @MainActor static var handler: ((Action) async throws -> String)?

    @MainActor static func run(_ action: Action) async throws -> String {
        guard let handler else { throw ScooterActionError.unavailable }
        return try await handler(action)
    }
}

struct ScooterActionError: Error, CustomLocalizedStringResourceConvertible {
    let message: String
    static let unavailable = ScooterActionError(message: "Open Cruisr to control your scooter.")
    var localizedStringResource: LocalizedStringResource { LocalizedStringResource(stringLiteral: message) }
}

/// The Control Center lock toggle. Controls run in the widget extension, which can't reach the scooter, so this
/// opens Cruisr, which connects and locks or unlocks.
struct ScooterLockControlIntent: SetValueIntent {
    static let title: LocalizedStringResource = "Lock scooter"
    static let description = IntentDescription("Locks or unlocks your scooter with Cruisr.")
    static let openAppWhenRun = true
    static let isDiscoverable = false

    @Parameter(title: "Locked")
    var value: Bool

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try await ScooterActions.run(value ? .lock : .unlock)
        return .result()
    }
}
