import Foundation
import Combine
import WatchConnectivity
import NaveeCore

/// Keeps the Apple Watch app up to date and carries out what it asks. The phone stays the only Bluetooth link to
/// the scooter: the Watch gets a `WatchSnapshot` (as application context, plus a live message while it's open)
/// and sends `WatchCommand`s back.
@MainActor
final class WatchBridge: ObservableObject {
    private weak var vm: ScooterViewModel?
    private weak var recorder: RideRecorder?
    private weak var nav: NavigationSession?
    private weak var charges: ChargeRecorder?
    private let relay = WatchSessionRelay()
    private var cancellables: Set<AnyCancellable> = []
    private var lastSent: WatchSnapshot?
    private var lastPush = Date.distantPast

    func attach(vm: ScooterViewModel, recorder: RideRecorder, nav: NavigationSession, charges: ChargeRecorder) {
        guard self.vm == nil, WCSession.isSupported() else { return }
        self.vm = vm; self.recorder = recorder; self.nav = nav; self.charges = charges
        relay.onCommand = { [weak self] command in self?.perform(command) }
        relay.onActivated = { [weak self] in self?.push(force: true) }
        relay.activate()

        // Changes push themselves; the tick only keeps a "still live" resend going (every 30 s, see `push`).
        let tick = Timer.publish(every: 30, on: .main, in: .common, tolerance: 5).autoconnect().map { _ in () }
        Publishers.MergeMany(
            vm.$readings.map { _ in () }.eraseToAnyPublisher(),
            vm.$connectionState.map { _ in () }.eraseToAnyPublisher(),
            vm.$changeMessage.map { _ in () }.eraseToAnyPublisher(),
            recorder.$state.map { _ in () }.eraseToAnyPublisher(),
            nav.$phase.map { _ in () }.eraseToAnyPublisher(),
            nav.$guidance.map { _ in () }.eraseToAnyPublisher(),
            tick.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.push() }
        .store(in: &cancellables)
    }

    // MARK: Commands from the Watch

    private func perform(_ command: WatchCommand) {
        guard let vm, let recorder else { return }
        switch command {
        case .lock: if vm.isReady { vm.setLocked(true) }
        case .unlock: if vm.isReady { vm.setLocked(false) }
        case .startRide: recorder.start()
        case .finishRide: _ = recorder.finish()
        case .refresh: break
        }
        push(force: true)
    }

    // MARK: Snapshot to the Watch

    private func push(force: Bool = false) {
        guard let snap = makeSnapshot() else { return }
        var compare = snap; compare.updatedAt = lastSent?.updatedAt ?? snap.updatedAt
        // Unchanged: resend at most every 30 s so the Watch can tell the data is live.
        if !force, compare == lastSent, Date().timeIntervalSince(lastPush) < 30 { return }
        // Changed: at most every 2 s, except state flips (lock, ride, link) which go straight away.
        let flipped = snap.locked != lastSent?.locked || snap.recording != lastSent?.recording
            || snap.link != lastSent?.link || snap.navigating != lastSent?.navigating
        if !force, !flipped, Date().timeIntervalSince(lastPush) < 2 { return }
        lastSent = snap
        lastPush = Date()
        relay.send(snap)
    }

    private func makeSnapshot() -> WatchSnapshot? {
        guard let vm, let recorder, let nav else { return nil }
        let r = vm.readings
        let metric = vm.useMetric
        var s = WatchSnapshot()
        switch vm.connectionState {
        case .ready: s.link = vm.isDemo ? .demo : .ready
        case .authenticating: s.link = .connecting
        default: s.link = .none
        }
        s.scooterName = vm.displayName
        s.batteryPct = r.batteryPercent
        s.charging = ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw)
        s.range = Units.distance(r.remainingRangeKm, metric: metric, decimals: 0).map { "\($0) left" }
        s.locked = r.locked
        s.speedUnit = Units.speedUnit(metric)
        if let kmh = r.speedKmh { s.speed = Units.speedValue(kmh, metric: metric) }

        s.recording = recorder.isRecording
        s.rideStartedAt = recorder.startedAt
        if recorder.isRecording { s.rideDistance = Units.distance(recorder.distanceKm, metric: metric, decimals: 1) }

        s.navigating = nav.isNavigating
        if nav.isNavigating {
            if let g = nav.guidance, let steps = nav.route?.steps, g.nextStepIndex < steps.count {
                s.navTurn = steps[g.nextStepIndex].instruction
                s.navTurnDistance = LiveActivityController.shortDistance(g.distanceToNextM, metric: metric)
            }
            if nav.guidance?.arrived == true { s.navTurn = "Arrived"; s.navTurnDistance = nil }
            if let f = nav.forecast { s.navArrival = "arrive \(max(0, Int(f.arrivalPercent.rounded())))%" }
        }
        s.message = vm.changeMessage
        return s
    }
}

/// The WCSession delegate. Kept off the main actor (WatchConnectivity calls it on its own queue) and hops to
/// the main queue for anything that touches the app.
final class WatchSessionRelay: NSObject, WCSessionDelegate {
    var onCommand: ((WatchCommand) -> Void)?
    var onActivated: (() -> Void)?

    func activate() {
        let s = WCSession.default
        s.delegate = self
        s.activate()
    }

    func send(_ snap: WatchSnapshot) {
        let s = WCSession.default
        guard s.activationState == .activated, s.isPaired, s.isWatchAppInstalled else { return }
        let payload = snap.encoded()
        try? s.updateApplicationContext(payload)
        if s.isReachable { s.sendMessage(payload, replyHandler: nil, errorHandler: nil) }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        guard state == .activated else { return }
        DispatchQueue.main.async { self.onActivated?() }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { DispatchQueue.main.async { self.onActivated?() } }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let c = WatchCommand.from(message) else { return }
        DispatchQueue.main.async { self.onCommand?(c) }
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                 replyHandler: @escaping ([String: Any]) -> Void) {
        replyHandler([:])
        guard let c = WatchCommand.from(message) else { return }
        DispatchQueue.main.async { self.onCommand?(c) }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }   // switching to a different Watch
}
