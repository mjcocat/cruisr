import Foundation
import NaveeCore

/// Drives the app against the in-memory FakeScooter so the whole UI works with no hardware. Runs entirely on
/// the main thread on a 1 s timer: advances the simulation, polls, and injects a ride frame for live speed.
final class DemoDriver: SessionDelegate {
    static let identity: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    static let modelID = 25382   // present the demo as a UT5 MAX

    let scooter = FakeScooter(ownerIdentity: identity)
    private let loop: LoopbackTransport
    private let session: Session
    private var timer: Timer?

    var onState: ((SessionState) -> Void)?
    var onReadings: ((Readings) -> Void)?
    var onChange: ((ChangeOutcome) -> Void)?
    var onPin: (([Int]?) -> Void)?

    init() {
        loop = LoopbackTransport(scooter: scooter)
        session = Session(transport: loop, key: OwnerKey(bytes: Self.identity), modelID: Self.modelID)
        loop.session = session
        session.delegate = self
    }

    func start() {
        session.start(); loop.pump()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        scooter.tick(seconds: 1)
        session.poll(); loop.pump()
        session.receive(scooter.rideFrame())   // live speed/trip
    }

    /// Goes through the same gate as a real scooter; returns why it wasn't sent, if it wasn't.
    func setLocked(_ locked: Bool) -> ChangeRefusal? { defer { loop.pump() }; return session.setLocked(locked) }
    func apply(_ setting: ScooterSetting, value: Int) -> ChangeRefusal? { defer { loop.pump() }; return session.change(setting, to: value) }
    func setPin(_ digits: [Int]) -> ChangeRefusal? { defer { loop.pump() }; return session.setPin(digits) }
    func clearPin() -> ChangeRefusal? { defer { loop.pump() }; return session.clearPin() }
    func setChargeStart(unixSeconds: Int64, tzOffsetSeconds: Int) -> ChangeRefusal? {
        defer { loop.pump() }
        return session.setChargeStart(unixSeconds: unixSeconds, tzOffsetSeconds: tzOffsetSeconds,
                                      nowUnixSeconds: Int64(Date().timeIntervalSince1970))
    }
    func revealPin() { session.revealPin(); loop.pump() }
    func release() -> ChangeRefusal? { defer { loop.pump() }; return session.release() }

    // Demo-only toggles exposed in the UI.
    var isRiding: Bool { scooter.demo.riding }
    var isCharging: Bool { scooter.demo.charging }
    func setRiding(_ on: Bool) { scooter.demo.riding = on; if on { scooter.demo.charging = false } }
    func setCharging(_ on: Bool) { scooter.demo.charging = on; if on { scooter.demo.riding = false } }

    func session(_ session: Session, didChangeState state: SessionState) { onState?(state) }
    func session(_ session: Session, didUpdate readings: Readings) { onReadings?(readings) }
    func session(_ session: Session, didFinish change: ChangeOutcome) { onChange?(change) }
    func session(_ session: Session, didRevealPin digits: [Int]?) { onPin?(digits) }
}
