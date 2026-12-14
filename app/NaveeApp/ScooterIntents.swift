import Foundation
import Combine
import AppIntents
import WidgetKit
import NaveeCore

/// Runs Siri / Shortcuts / Control Center actions in the app: connects to the last scooter if needed (the app may
/// have been launched in the background just for this), then acts through the same safety gate as a tap.
@MainActor
enum ScooterIntentRunner {
    static var vm: ScooterViewModel { ScooterViewModel.shared }

    /// Make sure a real scooter is connected, reconnecting to the last one used.
    static func ensureReady(timeout: TimeInterval = 20) async throws {
        if vm.isReady, !vm.isDemo { return }
        guard let target = vm.lastUsedScooter else {
            throw ScooterActionError(message: String(localized: "Open Cruisr and connect to your scooter first."))
        }
        if !vm.isReady { vm.reconnect(target) }
        let deadline = Date().addingTimeInterval(timeout)
        while !vm.isReady, Date() < deadline { try await Task.sleep(nanoseconds: 250_000_000) }
        guard vm.isReady else {
            throw ScooterActionError(message: String(localized: "Couldn't reach \(target.name). Is it switched on and nearby?"))
        }
        // Give the first status and motion reports a moment, so the change gate has fresh readings.
        try await Task.sleep(nanoseconds: 1_500_000_000)
    }

    static func setLocked(_ locked: Bool) async throws -> String {
        try await ensureReady()
        if vm.readings.locked == locked {
            return locked ? String(localized: "\(vm.displayName) is already locked.")
                          : String(localized: "\(vm.displayName) is already unlocked.")
        }
        vm.setLocked(locked)
        let deadline = Date().addingTimeInterval(8)
        while vm.readings.locked != locked, Date() < deadline { try await Task.sleep(nanoseconds: 250_000_000) }
        guard vm.readings.locked == locked else {
            throw ScooterActionError(message: vm.changeMessage ?? String(localized: "The scooter didn't confirm. Try again in Cruisr."))
        }
        return locked ? String(localized: "\(vm.displayName) is locked.") : String(localized: "\(vm.displayName) is unlocked.")
    }

    static func batterySummary() -> String {
        if vm.isReady, let p = vm.readings.batteryPercent {
            let range = Units.distance(vm.readings.remainingRangeKm, metric: vm.useMetric, decimals: 0)
            return range.map { String(localized: "\(vm.displayName) is at \(p)%, about \($0) left.") }
                ?? String(localized: "\(vm.displayName) is at \(p)%.")
        }
        if let s = ScooterSnapshot.load(), let p = s.batteryPercent {
            let when = s.updated.formatted(.relative(presentation: .named))
            return String(localized: "\(s.name) was at \(p)% when Cruisr last saw it, \(when).")
        }
        return String(localized: "Cruisr hasn't read your scooter's battery yet. Open Cruisr and connect first.")
    }

    static func register() {
        ScooterActions.handler = { action in
            try await setLocked(action == .lock)
        }
    }
}

// MARK: Siri and Shortcuts intents (run in the app, in the background)

struct LockScooterIntent: AppIntent {
    static let title: LocalizedStringResource = "Lock scooter"
    static let description = IntentDescription("Connects to your scooter and locks it.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScooterIntentRunner.setLocked(true)))
    }
}

struct UnlockScooterIntent: AppIntent {
    static let title: LocalizedStringResource = "Unlock scooter"
    static let description = IntentDescription("Connects to your scooter and unlocks it.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        .result(dialog: IntentDialog(stringLiteral: try await ScooterIntentRunner.setLocked(false)))
    }
}

struct ScooterBatteryIntent: AppIntent {
    static let title: LocalizedStringResource = "Scooter battery"
    static let description = IntentDescription("Tells you your scooter's battery level and range.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        let percent = (ScooterIntentRunner.vm.isReady ? ScooterIntentRunner.vm.readings.batteryPercent : nil)
            ?? ScooterSnapshot.load()?.batteryPercent ?? 0
        return .result(value: percent, dialog: IntentDialog(stringLiteral: ScooterIntentRunner.batterySummary()))
    }
}

struct StartRideIntent: AppIntent {
    static let title: LocalizedStringResource = "Start ride recording"
    static let description = IntentDescription("Starts recording a ride in Cruisr.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let recorder = RideRecorder.shared
        guard !recorder.isRecording else { return .result(dialog: "A ride is already recording.") }
        recorder.start()
        return .result(dialog: "Recording your ride.")
    }
}

struct FinishRideIntent: AppIntent {
    static let title: LocalizedStringResource = "Finish ride recording"
    static let description = IntentDescription("Stops and saves the ride Cruisr is recording.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let recorder = RideRecorder.shared
        guard recorder.isRecording else { return .result(dialog: "No ride is recording.") }
        _ = recorder.finish()
        return .result(dialog: "Ride saved.")
    }
}

struct CruisrShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LockScooterIntent(),
                    phrases: ["Lock my scooter with \(.applicationName)", "\(.applicationName) lock"],
                    shortTitle: "Lock scooter", systemImageName: "lock.fill")
        AppShortcut(intent: UnlockScooterIntent(),
                    phrases: ["Unlock my scooter with \(.applicationName)", "\(.applicationName) unlock"],
                    shortTitle: "Unlock scooter", systemImageName: "lock.open.fill")
        AppShortcut(intent: ScooterBatteryIntent(),
                    phrases: ["Scooter battery in \(.applicationName)", "How much charge does my scooter have in \(.applicationName)"],
                    shortTitle: "Scooter battery", systemImageName: "battery.75percent")
        AppShortcut(intent: StartRideIntent(),
                    phrases: ["Start a ride with \(.applicationName)", "Record a ride with \(.applicationName)"],
                    shortTitle: "Start ride", systemImageName: "record.circle")
        AppShortcut(intent: FinishRideIntent(),
                    phrases: ["Finish my ride with \(.applicationName)", "Stop recording with \(.applicationName)"],
                    shortTitle: "Finish ride", systemImageName: "stop.circle")
    }
}

// MARK: Widget snapshot

/// Keeps the widgets' snapshot current: written on meaningful changes, at most every 30 seconds otherwise.
@MainActor
final class WidgetSnapshotWriter {
    static let shared = WidgetSnapshotWriter()
    private var cancellables = Set<AnyCancellable>()
    private var last: ScooterSnapshot?
    private var lastReload = Date.distantPast

    func attach(_ vm: ScooterViewModel) {
        guard cancellables.isEmpty else { return }
        vm.$readings.combineLatest(vm.$connectionState)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak vm] _, _ in if let vm { self?.update(vm) } }
            .store(in: &cancellables)
    }

    private func update(_ vm: ScooterViewModel) {
        guard !vm.isDemo else { return }
        let r = vm.readings
        let connected = vm.isReady
        // Disconnected: keep the last values, just mark them as last seen.
        guard connected || last != nil || ScooterSnapshot.load() != nil else { return }
        var s = last ?? ScooterSnapshot.load() ?? ScooterSnapshot(name: vm.displayName, batteryPercent: nil, rangeKm: nil,
                                                                  metric: vm.useMetric, locked: nil, charging: false,
                                                                  connected: false, updated: Date())
        if connected {
            s.name = vm.displayName
            s.batteryPercent = r.batteryPercent ?? s.batteryPercent
            s.rangeKm = r.remainingRangeKm ?? s.rangeKm
            s.locked = r.locked ?? s.locked
            s.charging = ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw)
            s.updated = Date()
        }
        s.metric = vm.useMetric
        s.connected = connected
        let important = last.map { $0.batteryPercent != s.batteryPercent || $0.locked != s.locked
            || $0.charging != s.charging || $0.connected != s.connected
            || abs(($0.rangeKm ?? 0) - (s.rangeKm ?? 0)) >= 1.6 } ?? true   // a mile or more of range
        // Widget reloads from the background count against a small daily budget (and wake the widget process),
        // so only a real change reloads them: battery %, lock, charging, connection, a mile of range. Anything
        // else is saved at most every 5 minutes, for the widget's own refresh to pick up.
        guard important || Date().timeIntervalSince(lastReload) > 300 else { return }
        s.save()
        last = s
        lastReload = Date()
        guard important else { return }
        WidgetCenter.shared.reloadAllTimelines()
        ControlCenter.shared.reloadAllControls()
    }
}
