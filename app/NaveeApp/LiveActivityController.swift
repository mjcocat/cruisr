import Foundation
import Combine
import ActivityKit
import NaveeCore

/// Runs the Lock Screen / Dynamic Island Live Activity: while a ride is recording, while navigating, and while a
/// charge is being logged. Updates are throttled (every few seconds on the move, every half minute charging).
@MainActor
final class LiveActivityController: ObservableObject {
    @Published var enabled: Bool = UserDefaults.standard.object(forKey: "liveActivity.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "liveActivity.enabled"); refresh(force: true) }
    }

    private weak var vm: ScooterViewModel?
    private weak var recorder: RideRecorder?
    private weak var nav: NavigationSession?
    private weak var charges: ChargeRecorder?
    private var activity: Activity<CruisrActivityAttributes>?
    private var lastPush = Date.distantPast
    private var lastState: CruisrActivityAttributes.ContentState?
    private var cancellables: Set<AnyCancellable> = []

    func attach(vm: ScooterViewModel, recorder: RideRecorder, nav: NavigationSession, charges: ChargeRecorder) {
        guard self.vm == nil else { return }
        self.vm = vm; self.recorder = recorder; self.nav = nav; self.charges = charges
        // Pick up an activity left over from a previous launch (updated or ended on the first refresh), and end any
        // others: earlier builds or launches could leave several behind, frozen on old numbers.
        let leftover = Activity<CruisrActivityAttributes>.activities
        activity = leftover.first
        for a in leftover.dropFirst() { Task { await a.end(nil, dismissalPolicy: .immediate) } }
        // Readings, ride and navigation changes drive updates; the tick only catches the quiet stretches.
        let tick = Timer.publish(every: 5, on: .main, in: .common, tolerance: 1).autoconnect().map { _ in () }
        Publishers.MergeMany(
            vm.$readings.map { _ in () }.eraseToAnyPublisher(),
            recorder.$state.map { _ in () }.eraseToAnyPublisher(),
            nav.$phase.map { _ in () }.eraseToAnyPublisher(),
            nav.$guidance.map { _ in () }.eraseToAnyPublisher(),
            charges.$current.map { _ in () }.eraseToAnyPublisher(),
            tick.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.refresh() }
        .store(in: &cancellables)
    }

    private var mode: CruisrActivityAttributes.Mode? {
        guard enabled, let vm, let recorder, let nav, let charges else { return nil }
        if nav.isNavigating { return .navigating }
        if recorder.isRecording { return .riding }
        if charges.current != nil, ChargeDetector.isCharging(current: vm.readings.current, chargingState: vm.readings.chargingStateRaw) {
            return .charging
        }
        return nil
    }

    private func refresh(force: Bool = false) {
        guard let mode else {
            if activity != nil || lastState != nil { end() }
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let state = makeState(mode) else { return }
        let interval: TimeInterval = mode == .charging ? 30 : 2
        if !force, activity != nil, state == lastState || Date().timeIntervalSince(lastPush) < interval { return }
        lastPush = Date()
        lastState = state
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(mode == .charging ? 15 * 60 : 120))
        // A stale activity (no update for a couple of minutes, e.g. while iOS paused Cruisr) is still on screen and
        // still takes updates. Replacing it with a new one left the old one behind on the Lock Screen, frozen.
        if let activity, activity.activityState == .active || activity.activityState == .stale {
            Task { await activity.update(content) }
            endAll(except: activity)
        } else {
            endAll(except: nil)
            let attrs = CruisrActivityAttributes(scooterName: vm?.displayName ?? "Scooter")
            activity = try? Activity.request(attributes: attrs, content: content, pushType: nil)
        }
    }

    /// Nothing to show: end ours, and any other Cruisr activity still on screen.
    private func end() {
        activity = nil
        lastState = nil
        endAll(except: nil)
    }

    private func endAll(except keep: Activity<CruisrActivityAttributes>?) {
        for a in Activity<CruisrActivityAttributes>.activities where a.id != keep?.id && a.activityState != .ended
            && a.activityState != .dismissed {
            Task { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    private func makeState(_ mode: CruisrActivityAttributes.Mode) -> CruisrActivityAttributes.ContentState? {
        guard let vm, let recorder, let nav, let charges else { return nil }
        let r = vm.readings
        let metric = vm.useMetric
        let unit = Units.speedUnit(metric)
        let charging = ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw)
        let range = Units.distance(r.remainingRangeKm, metric: metric, decimals: 0).map { "\($0) left" }
        switch mode {
        case .riding:
            let gps = Units.speedValue(r.speedKmh ?? 0, metric: metric)
            return .init(mode: .riding, batteryPct: r.batteryPercent, speed: gps, speedUnit: unit, range: range,
                         detail: Units.distance(recorder.distanceKm, metric: metric, decimals: 1).map { "\($0) this ride" },
                         detailValue: nil, timerStart: recorder.startedAt, timerEnd: nil, charging: charging)
        case .navigating:
            var turn: String? = nil, turnDistance: String? = nil
            if let g = nav.guidance, let steps = nav.route?.steps, g.nextStepIndex < steps.count {
                turn = steps[g.nextStepIndex].instruction
                turnDistance = LiveActivityController.shortDistance(g.distanceToNextM, metric: metric)
            }
            if nav.guidance?.arrived == true { turn = "Arrived"; turnDistance = nil }
            let empty = nav.forecast.map { Units.distance($0.rangeToEmptyM / 1000, metric: metric, decimals: 1).map { "\($0) to empty" } } ?? nil
            return .init(mode: .navigating, batteryPct: r.batteryPercent,
                         speed: Units.speedValue(nav.liveCruiseKmh ?? r.speedKmh ?? 0, metric: metric), speedUnit: unit,
                         range: empty ?? range, detail: turn, detailValue: turnDistance, timerStart: nil, timerEnd: nil,
                         charging: charging)
        case .charging:
            let minutes = charges.minutesToFull(r)
            let limit = (r.chargeLimitPercent ?? 0) > 0 ? r.chargeLimitPercent! : 100
            return .init(mode: .charging, batteryPct: r.batteryPercent, speed: nil, speedUnit: unit, range: range,
                         detail: minutes.map { _ in "to \(limit)%" } ?? "Charging", detailValue: nil, timerStart: nil,
                         timerEnd: minutes.map { Date().addingTimeInterval($0 * 60) }, charging: true)
        }
    }

    /// "600 ft" / "0.3 mi" / "150 m" / "1.2 km".
    static func shortDistance(_ m: Double, metric: Bool) -> String {
        if metric { return m < 950 ? "\(Int((m / 10).rounded()) * 10) m" : String(format: "%.1f km", m / 1000) }
        let ft = m * 3.28084
        return ft < 1000 ? "\(Int((ft / 50).rounded()) * 50) ft" : String(format: "%.1f mi", m / 1609.344)
    }
}
