import SwiftUI
import LocalAuthentication

/// Optional Face ID / Touch ID lock for the whole app, plus a check before actions that could hand the scooter
/// to someone else (showing the PIN, releasing the scooter, changing the owner key). Falls back to the device
/// passcode, so it works when Face ID fails or isn't set up.
final class AppLock: ObservableObject {
    enum Relock: Int, CaseIterable, Identifiable {
        case immediately = 0, oneMinute = 60, fiveMinutes = 300, fifteenMinutes = 900, thirtyMinutes = 1800, oneHour = 3600
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .immediately: return "Immediately"
            case .oneMinute: return "After 1 minute"
            case .fiveMinutes: return "After 5 minutes"
            case .fifteenMinutes: return "After 15 minutes"
            case .thirtyMinutes: return "After 30 minutes"
            case .oneHour: return "After 1 hour"
            }
        }
    }

    @Published var enabled: Bool = UserDefaults.standard.bool(forKey: "security.appLock") {
        didSet { UserDefaults.standard.set(enabled, forKey: "security.appLock"); if !enabled { locked = false } }
    }
    @Published var relock: Relock = Relock(rawValue: UserDefaults.standard.integer(forKey: "security.relock")) ?? .immediately {
        didSet { UserDefaults.standard.set(relock.rawValue, forKey: "security.relock") }
    }
    /// The lock screen is up.
    @Published private(set) var locked: Bool

    private var backgroundedAt: Date?
    /// A system prompt is up (it makes the app briefly inactive; that mustn't cover or relock the app).
    @MainActor static var authenticating = false

    init() {
        locked = UserDefaults.standard.bool(forKey: "security.appLock")
    }

    /// "Face ID", "Touch ID", "Optic ID" or "Passcode", for labels.
    var methodName: String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch ctx.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return "Passcode"
        }
    }

    var methodSymbol: String {
        switch methodName { case "Face ID": return "faceid"; case "Touch ID": return "touchid"; case "Optic ID": return "opticid"; default: return "lock.fill" }
    }

    /// Whether the device has a passcode (without one there's nothing to check against).
    var available: Bool { LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) }

    @MainActor
    func scenePhaseChanged(_ phase: ScenePhase) {
        // The lock is about who controls the scooter, not privacy: the app switcher shows the app as it was.
        guard enabled else { return }
        switch phase {
        case .background:
            backgroundedAt = Date()
        case .inactive:
            break
        case .active:
            if let t = backgroundedAt, Date().timeIntervalSince(t) >= Double(relock.rawValue) { locked = true }
            backgroundedAt = nil
        @unknown default: break
        }
    }

    /// Show the system prompt and unlock the app on success.
    @MainActor
    func unlock() async {
        guard locked, !AppLock.authenticating else { return }
        if await AppLock.authenticate(reason: "Unlock Cruisr") { locked = false }
    }

    /// Turn the lock on only after a successful check, so nobody locks themselves out by accident.
    @MainActor
    func setEnabled(_ on: Bool) async {
        if on { if await AppLock.authenticate(reason: "Turn on \(methodName) for Cruisr") { enabled = true } }
        else { enabled = false }
    }

    /// Ask before a sensitive action. True when the person passed, or when the device has no passcode at all.
    @MainActor
    static func authenticate(reason: String) async -> Bool {
        authenticating = true
        defer { authenticating = false }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Cancel"
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else { return true }
        return (try? await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) ?? false
    }
}

/// Covers the app while it's locked, and asks for Face ID straight away: the launch picture (forest path and
/// logo) with the unlock button low on the path.
struct LockScreen: View {
    @EnvironmentObject var lock: AppLock

    var body: some View {
        ZStack {
            SplashView()
            VStack(spacing: 16) {
                Spacer()
                Label("Cruisr is locked", systemImage: "lock.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 6)
                Button { Task { await lock.unlock() } } label: {
                    Label("Unlock with \(lock.methodName)", systemImage: lock.methodSymbol)
                        .font(.headline)
                        .padding(.horizontal, 24).padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(.black)
            }
            .padding(.bottom, 90)
        }
        .task { await lock.unlock() }
    }
}

/// Security in one place: the app lock (Face ID before anyone can use Cruisr, and how soon it locks again)
/// and, with a scooter connected, its Find My and handlebar PIN. Proximity unlock is in the Settings tab.
struct SecurityView: View {
    @EnvironmentObject var lock: AppLock
    @EnvironmentObject var vm: ScooterViewModel

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { lock.enabled }, set: { on in Task { await lock.setEnabled(on) } })) {
                    Label("Require \(lock.methodName)", systemImage: lock.methodSymbol)
                }
                .disabled(!lock.available)
                if lock.enabled {
                    Frozen(key: "\(lock.relock)") {
                        Picker("Lock again", selection: $lock.relock) {
                            ForEach(AppLock.Relock.allCases) { Text($0.label).tag($0) }
                        }
                    }
                    .equatable()
                }
            } header: {
                Text("App lock")
            } footer: {
                if !lock.available {
                    Text("Set a passcode in iOS Settings to use this.")
                } else {
                    Text("Asks for \(lock.methodName) before anyone can use Cruisr, when you open it and after you've been away for the time you choose. Showing the handlebar PIN, releasing the scooter and changing the owner key always ask, even with this off.")
                }
            }
            if vm.isReady, !vm.isDemo {
                Section {
                    NavigationLink { FindMyInfoView() } label: { Label("Find My and handlebar PIN", systemImage: "location.circle") }
                } header: {
                    Text(vm.displayName)
                } footer: {
                    Text("Proximity unlock and the lock itself are in the Settings tab.")
                }
            }
        }
        .navigationTitle("Security")
    }
}

/// App-wide settings (not the scooter's): units, ride recording, about. Security has its own page.
struct AppSettingsView: View {
    @EnvironmentObject var lock: AppLock
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var live: LiveActivityController
    @EnvironmentObject var cloud: CloudSync
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var presence: PresenceService
    /// Section notes tucked behind info buttons; these are the open ones.
    @State private var openNotes: Set<String> = []

    var body: some View {
        List {
            Section {
                Frozen(key: "\(vm.useMetric)") {
                    Picker("Distance and speed", selection: $vm.useMetric) {
                        Text("Miles / mph").tag(false)
                        Text("Kilometers / km/h").tag(true)
                    }
                }
                .equatable()
            } header: {
                InfoHeader("Units", id: "units", open: $openNotes, about: "About units")
            } footer: {
                if openNotes.contains("units") { Text("How Cruisr shows distance and speed. The scooter's own dashboard has a separate setting, under Settings & controls; changing that one from Cruisr changes this too.") }
            }

            Section {
                Toggle("Record rides automatically", isOn: $recorder.autoRecord)
            } header: {
                InfoHeader("Rides", id: "rides", open: $openNotes, about: "About ride recording")
            } footer: {
                if openNotes.contains("rides") { Text("Starts recording once the scooter has been moving for a few seconds and saves the ride after five minutes stopped.") }
            }

            Section {
                Toggle("Live Activity", isOn: $live.enabled)
            } header: {
                InfoHeader("Lock Screen", id: "live", open: $openNotes, about: "About the Live Activity")
            } footer: {
                if openNotes.contains("live") { Text("Shows speed, battery and range on the Lock Screen and in the Dynamic Island while you ride or navigate, and time to full while charging.") }
            }

            Section {
                Toggle(isOn: Binding(get: { presence.enabled }, set: { presence.setEnabled($0) })) {
                    Label("Show family who's connected", systemImage: "person.2.wave.2")
                }
                if presence.enabled {
                    TextField("This iPhone's name, e.g. Emma's iPhone", text: $presence.phoneName)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                }
            } header: {
                InfoHeader("Family", id: "family", open: $openNotes, about: "About sharing who's connected")
            } footer: {
                if presence.enabled && presence.phoneName.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Give this iPhone a name so family members see who has the scooter. Until then it shows as \"another iPhone\".")
                } else if openNotes.contains("family") {
                    Text("A scooter connects to one phone at a time. When this iPhone connects to a scooter or lets it go, Cruisr leaves a note in iCloud, encrypted with that scooter's key, so only phones it's shared with can read it. The Connect screen shows whose phone each scooter is on. Needs iCloud.")
                }
            }

            Section {
                Toggle(isOn: Binding(get: { cloud.enabled }, set: { cloud.setEnabled($0) })) {
                    Label("Sync with iCloud", systemImage: "icloud")
                }
                if cloud.enabled {
                    HStack {
                        Text("Status")
                        Spacer()
                        Text(cloudStatus).foregroundStyle(Theme.muted).multilineTextAlignment(.trailing)
                    }
                    Button("Sync now") { cloud.refresh() }
                }
            } header: {
                InfoHeader("iCloud", id: "icloud", open: $openNotes, about: "About iCloud sync")
            } footer: {
                if openNotes.contains("icloud") { Text("Keeps your rides, charge history, maintenance reminders and saved scooters the same on every iPhone and iPad signed in to your iCloud account, in your private iCloud. Your owner key goes in iCloud Keychain, end-to-end encrypted, so a new iPhone is ready to ride.") }
            }

            Section {
                NavigationLink { AboutView() } label: { Label("About Cruisr", systemImage: "info.circle") }
            }
        }
        .navigationTitle("App settings")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeInOut(duration: 0.2), value: openNotes)
    }

    private var cloudStatus: String {
        switch cloud.status {
        case .off: String(localized: "Off")
        case .starting, .syncing: String(localized: "Syncing…")
        case .upToDate(let d): String(localized: "Up to date \(d.formatted(.relative(presentation: .named)))")
        case .noAccount: String(localized: "Sign in to iCloud in Settings")
        case .failed(let why): why
        }
    }
}
