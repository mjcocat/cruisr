import XCTest
@testable import NaveeCore

/// Changes from the first ST3 Pro hardware test: PIN state (0x7A) and reveal, proximity unlock gated on the
/// PIN, and the new light / start-speed controls with their readbacks.
final class HardwareFeedbackTests: XCTestCase {
    let id: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    var now: Int64 = 1_000

    final class Delegate: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        var revealed: [[Int]?] = []
        func session(_ s: Session, didChangeState state: SessionState) {}
        func session(_ s: Session, didUpdate readings: Readings) {}
        func session(_ s: Session, didFinish change: ChangeOutcome) { outcomes.append(change) }
        func session(_ s: Session, didRevealPin digits: [Int]?) { revealed.append(digits) }
    }

    private func connect(model: Int = 23452) -> (Session, LoopbackTransport, Delegate) {
        let loop = LoopbackTransport(scooter: FakeScooter(ownerIdentity: id))
        let s = Session(transport: loop, key: OwnerKey(bytes: id), modelID: model, clock: { [unowned self] in self.now })
        let d = Delegate(); s.delegate = d; loop.session = s
        s.start(); loop.pump()
        return (s, loop, d)
    }
    private func stopped(_ s: Session, _ loop: LoopbackTransport) { s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump() }

    func testPinStateParsing() {
        XCTAssertEqual(PinState(payload: [1, 1, 2, 3, 4]), PinState(payload: [1, 1, 2, 3, 4]))
        let on = PinState(payload: [1, 1, 2, 3, 4])!
        XCTAssertTrue(on.enabled); XCTAssertTrue(on.configured); XCTAssertEqual(on.digits, [1, 2, 3, 4])
        let none = PinState(payload: [0, 0xFF, 0xFF, 0xFF, 0xFF])!
        XCTAssertFalse(none.enabled); XCTAssertFalse(none.configured); XCTAssertNil(none.digits)
        XCTAssertNil(PinState(payload: [2, 1, 2, 3, 4]))   // not 0/1
        XCTAssertNil(PinState(payload: [1, 1, 2, 3]))      // wrong length
    }

    func testPinStateIsReadAfterLoginAndAfterChanges() {
        let (s, loop, _) = connect()
        XCTAssertEqual(s.store.readings.pinEnabled, false)
        stopped(s, loop)
        XCTAssertNil(s.setPin([4, 7, 1, 9])); loop.pump()
        XCTAssertEqual(s.store.readings.pinEnabled, true)
        XCTAssertEqual(s.store.readings.pinConfigured, true)
        stopped(s, loop)
        XCTAssertNil(s.clearPin()); loop.pump()
        XCTAssertEqual(s.store.readings.pinEnabled, false)
    }

    func testRevealPinGoesOnlyToTheDelegateOnce() {
        let (s, loop, d) = connect()
        stopped(s, loop)
        XCTAssertNil(s.setPin([4, 7, 1, 9])); loop.pump()
        XCTAssertTrue(d.revealed.isEmpty)                  // the refresh after the change doesn't reveal
        XCTAssertNil(s.revealPin()); loop.pump()
        XCTAssertEqual(d.revealed, [[4, 7, 1, 9]])
        s.poll(); loop.pump()
        XCTAssertEqual(d.revealed.count, 1)                // later traffic doesn't reveal again
    }

    func testProximityNeedsThePin() {
        let (s, loop, d) = connect()
        stopped(s, loop)
        let prox = SettingsCatalog.setting("proximity_key")!
        XCTAssertEqual(s.change(prox, to: 1), .pinOff)
        XCTAssertNil(s.setPin([4, 7, 1, 9])); loop.pump()
        stopped(s, loop)
        XCTAssertNil(s.change(prox, to: 1)); loop.pump()
        XCTAssertEqual(d.outcomes.last, .confirmed(key: "proximity_key", value: 1))
        XCTAssertEqual(s.store.readings.proximityKeyRaw, 1)
    }

    func testNewControlsAreOfferedAndConfirmed() {
        let st3 = Set(SettingsCatalog.forModel(23452).map(\.key))
        XCTAssertTrue(st3.isSuperset(of: ["headlight", "auto_sensor", "start_speed", "proximity_key"]))
        let (s, loop, d) = connect()
        s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump()   // unlocked + stopped
        for (key, value) in [("headlight", 1), ("auto_sensor", 1), ("start_speed", 3)] {
            stopped(s, loop)
            XCTAssertNil(s.change(SettingsCatalog.setting(key)!, to: value), key); loop.pump()
            XCTAssertEqual(d.outcomes.last, .confirmed(key: key, value: value), key)
        }
        XCTAssertEqual(s.refusal(SettingsCatalog.setting("start_speed")!, 6), .outOfRange)
    }

    func testProximityReadbackIsBitZero() {
        let store = ReadingStore()
        var payload = [UInt8](repeating: 0, count: 48); payload[13] = 0x03
        store.accept(NaveeProtocol.Frame(cmd: Command.readVehicle, flag: 0, data: [0] + payload, checksum: .standard), nowMs: 1)
        XCTAssertEqual(store.readings.proximityKeyRaw, 1)
    }
}

/// The ST3 Pro ambient light, replayed from Mike's capture of the official app (Dec 2026).
final class AmbientLightTests: XCTestCase {
    func testFramesMatchTheOfficialApp() throws {
        let s = SettingsCatalog.setting("ambient_light")!
        XCTAssertEqual(Hex.encode(try s.frame(0x0f, modelID: 23452)).lowercased(), "55aa005e010f6dfefd")
        XCTAssertEqual(Hex.encode(try s.frame(0, modelID: 23452)).lowercased(), "55aa005e01005efefd")
        XCTAssertEqual(Hex.encode(try s.frame(4, modelID: 23452)).lowercased(), "55aa005e010462fefd")
        XCTAssertThrowsError(try s.frame(16, modelID: 23452))
        XCTAssertFalse(s.supports(modelID: 25382))   // not mapped on the UT5 MAX
    }

    func testReadbackFromCapturedStatus() {
        // 0x70 replies from the capture: on with style 0x0f, then off (style kept).
        let on = "55aa00702a00010300000000020000001f01000100010000000300000000002800000000000000000100000000000199fefd"
        let off = "55aa00702a00010300000000020000000f01000100010000000300000000002800000000000000000100000000000189fefd"
        let store = ReadingStore()
        store.accept(try! NaveeProtocol.parse(Hex.decode(on)!), nowMs: 1)
        XCTAssertEqual(store.readings.ambientLightRaw, 15)
        store.accept(try! NaveeProtocol.parse(Hex.decode(off)!), nowMs: 2)
        XCTAssertEqual(store.readings.ambientLightRaw, 0)
        XCTAssertEqual(store.readings.ambientStyleRaw, 15)
        // The same status also shows miles, start speed 3 km/h and proximity unlock on.
        XCTAssertEqual(store.readings.metricUnits, false)
        XCTAssertEqual(store.readings.startSpeedRaw, 3)
        XCTAssertEqual(store.readings.proximityKeyRaw, 1)
    }

    func testCodesAreColorMajor() {
        XCTAssertEqual(AmbientLight.code(color: 0, animation: 0), 1)       // red, Always On
        XCTAssertEqual(AmbientLight.code(color: 4, animation: 1), 14)      // rainbow, Breathing
        XCTAssertEqual(AmbientLight.code(color: 4, animation: 2), 15)      // rainbow, Flowing
        XCTAssertEqual(AmbientLight.code(color: 0, animation: 3), 13)      // Marquee is rainbow only
        XCTAssertEqual(AmbientLight.code(color: 4, animation: 0), 7)       // Always On has no rainbow: blue
        XCTAssertEqual(AmbientLight.animation(of: 13), 3)
        XCTAssertEqual(AmbientLight.color(of: 13), 4)
        for c in 1...15 { XCTAssertEqual(AmbientLight.code(color: AmbientLight.color(of: c), animation: AmbientLight.animation(of: c)), c) }
    }
}
