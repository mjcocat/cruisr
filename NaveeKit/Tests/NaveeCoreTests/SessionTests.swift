import XCTest
@testable import NaveeCore

/// End-to-end: a Session logs into a FakeScooter and reads it, over both the AES-challenge and the
/// challenge-free paths, then locks and unlocks it. No Bluetooth involved.
final class SessionTests: XCTestCase {
    private func run(useChallenge: Bool) -> Session {
        let identity: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
        let scooter = FakeScooter(ownerIdentity: identity, useChallenge: useChallenge)
        let loop = LoopbackTransport(scooter: scooter)
        let session = Session(transport: loop, key: OwnerKey(bytes: identity))
        loop.session = session
        session.start(); loop.pump()
        session.poll(); loop.pump()
        return session
    }

    func testLoginWithChallenge() {
        let s = run(useChallenge: true)
        XCTAssertEqual(s.state, .ready)
        XCTAssertEqual(s.store.readings.batteryPercent, 78)
        XCTAssertEqual(s.store.readings.serial, "A1B2C3D4E5F6G7H8")
        XCTAssertEqual(s.store.readings.metricUnits, true)
        XCTAssertEqual(s.store.readings.chargeLimitPercent, 90)
        XCTAssertEqual(s.store.readings.meterVersion, "49.50.51.52")   // "1234" bytes
    }

    func testLoginChallengeFree() {
        let s = run(useChallenge: false)
        XCTAssertEqual(s.state, .ready)
        XCTAssertNotNil(s.store.readings.voltage)
    }

    func testWrongKeyIsRejected() {
        let scooter = FakeScooter(ownerIdentity: [0x88, 1, 2, 3, 4, 5])
        let loop = LoopbackTransport(scooter: scooter)
        let session = Session(transport: loop, key: OwnerKey(bytes: [0x88, 9, 9, 9, 9, 9]))
        loop.session = session
        session.start(); loop.pump()
        if case .failed = session.state {} else { XCTFail("expected failure, got \(session.state)") }
    }

    func testLockUnlock() {
        let identity: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
        let scooter = FakeScooter(ownerIdentity: identity)
        let loop = LoopbackTransport(scooter: scooter)
        let session = Session(transport: loop, key: OwnerKey(bytes: identity))
        loop.session = session
        session.start(); loop.pump()
        // No motion report yet: the gate holds the lock back (Volt's NO_MOTION_REPORT).
        XCTAssertEqual(session.setLocked(true), .noMotionReport)
        loop.pump()
        XCTAssertFalse(scooter.locked)
        session.receive(scooter.rideFrame())          // stopped
        XCTAssertNil(session.setLocked(true)); loop.pump()
        XCTAssertTrue(scooter.locked)
        session.receive(scooter.rideFrame()); session.poll(); loop.pump()
        XCTAssertNil(session.setLocked(false)); loop.pump()
        XCTAssertFalse(scooter.locked)
    }
}

final class OwnerKeyTests: XCTestCase {
    func testGenerateShape() {
        let key = OwnerKey.generate()
        XCTAssertEqual(key.hex.count, 12)
        XCTAssertTrue(key.hex.hasPrefix("88"))
        XCTAssertEqual(key.role, 0)
    }

    func testFromUserIDBigEndian() {
        // 0x123456 → six big-endian bytes 00 00 00 12 34 56 → top byte 0 → marker → 88 00 00 12 34 56.
        let key = OwnerKey.fromUserID(0x123456)!
        XCTAssertEqual(key.bytes, [0x88, 0x00, 0x00, 0x12, 0x34, 0x56])
        // An ID whose top byte is already nonzero keeps it.
        let big = OwnerKey.fromUserID(0x8899AABBCCDD)!
        XCTAssertEqual(big.bytes, [0x88, 0x99, 0xAA, 0xBB, 0xCC, 0xDD])
    }

    func testParseSetupText() {
        XCTAssertEqual(OwnerKeyExtraction.parse("886B33AF01C2")?.hex, "886B33AF01C2")
        XCTAssertEqual(OwnerKeyExtraction.parse("{ \"owner_identity\": \"886B33AF01C2\", \"role\": 1 }")?.role, 1)
        XCTAssertNil(OwnerKeyExtraction.parse("nope"))
    }

    func testFromAuthFrame() {
        let identity: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
        let frame = try! NaveeProtocol.auth(identity: identity, role: 0)
        XCTAssertEqual(OwnerKeyExtraction.fromAuthFrame(frame)?.bytes, identity)
        // Bare 9-byte payload also works.
        let payload: [UInt8] = [1, 0] + identity + [0]
        XCTAssertEqual(OwnerKeyExtraction.fromAuthFrame(payload)?.bytes, identity)
    }
}

/// The change gate, readback confirmation and serial check (Volt's MutationGate and "whose key goes where").
final class ChangeGateTests: XCTestCase {
    final class Delegate: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        var states: [SessionState] = []
        func session(_ s: Session, didChangeState state: SessionState) { states.append(state) }
        func session(_ s: Session, didUpdate readings: Readings) {}
        func session(_ s: Session, didFinish change: ChangeOutcome) { outcomes.append(change) }
    }

    let id: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    var now: Int64 = 1_000

    private func connect(model: Int = 23452, serial: String? = nil) -> (Session, LoopbackTransport, Delegate) {
        let loop = LoopbackTransport(scooter: FakeScooter(ownerIdentity: id))
        let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: model, expectedSerial: serial,
                              clock: { [unowned self] in self.now })
        let d = Delegate()
        session.delegate = d
        loop.session = session
        session.start(); loop.pump()
        return (session, loop, d)
    }

    private func stopped(_ s: Session, _ loop: LoopbackTransport) {
        s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump()
    }

    func testChangeIsConfirmedByReadback() {
        let (s, loop, d) = connect()
        stopped(s, loop)
        let traction = SettingsCatalog.setting("traction_control")!
        XCTAssertNil(s.change(traction, to: 1))
        XCTAssertEqual(s.refusal(traction, 0), .busy)      // one change at a time
        loop.pump()
        XCTAssertEqual(d.outcomes, [.confirmed(key: "traction_control", value: 1)])
        XCTAssertNil(s.refusal(traction, 0))
    }

    func testStaleStatusAndMovingAreRefused() {
        let (s, loop, _) = connect()
        let traction = SettingsCatalog.setting("traction_control")!
        stopped(s, loop)
        now += Session.motionMaxAgeMs + 1
        XCTAssertNotNil(s.refusal(traction, 1))            // the motion report is too old
        stopped(s, loop)
        now += Session.statusMaxAgeMs + 1
        s.receive(loop.scooter.rideFrame())               // fresh motion, but the status is old
        XCTAssertEqual(s.refusal(traction, 1), .staleStatus)
        loop.scooter.demo.riding = true
        for _ in 0..<5 { loop.scooter.tick() }
        s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump()
        XCTAssertEqual(s.refusal(traction, 1), .moving)
    }

    func testUnlockedAndModelRules() {
        let (s, loop, _) = connect(model: 23452)
        stopped(s, loop)
        XCTAssertNil(s.setLocked(true)); loop.pump()
        stopped(s, loop)
        // On the ST3 Pro, cruise control needs the scooter unlocked; traction control doesn't.
        XCTAssertEqual(s.refusal(SettingsCatalog.setting("cruise_control")!, 1), .locked)
        XCTAssertNil(s.refusal(SettingsCatalog.setting("traction_control")!, 1))
        XCTAssertEqual(s.refusal(SettingsCatalog.setting("charge_limit")!, 80), .notOffered)
        XCTAssertEqual(s.refusal(SettingsCatalog.setting("range_algorithm")!, 1), .outOfRange)
    }

    func testNoConfirmationTimesOut() {
        let (s, loop, d) = connect()
        stopped(s, loop)
        XCTAssertNil(s.change(SettingsCatalog.setting("traction_control")!, to: 1))
        // The scooter never answers.
        now += Session.confirmTimeoutMs + 1
        s.poll()
        XCTAssertEqual(d.outcomes, [.failed(key: "traction_control", value: 1, reason: "No reply from the scooter")])
        XCTAssertNil(s.refusal(SettingsCatalog.setting("traction_control")!, 1))
    }

    func testSerialMismatchStopsTheSession() {
        let (s, loop, d) = connect(serial: "SOMEOTHERSERIAL")
        if case .failed(let why) = s.state { XCTAssertTrue(why.contains("serial")) } else { XCTFail("\(s.state)") }
        loop.scooter.demo.riding = false
        XCTAssertEqual(s.setLocked(true), .notReady)
        XCTAssertTrue(d.outcomes.isEmpty)
    }

    func testSerialMatchAllowsChanges() {
        let (s, loop, _) = connect(serial: "a1b2c3d4e5f6g7h8 ")   // case and spacing don't matter
        XCTAssertEqual(s.state, .ready)
        XCTAssertTrue(s.serialChecked)
        stopped(s, loop)
        XCTAssertNil(s.setLocked(true))
    }

    func testRepliesDrivePolling() {
        final class Counting: SessionTransport {
            let scooter = FakeScooter(ownerIdentity: [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2])
            weak var session: Session?
            var statusReads = 0
            private var outbox: [[UInt8]] = []
            func send(_ f: [UInt8]) { if f[3] == Command.readVehicle { statusReads += 1 }; outbox.append(f) }
            func pump() { while !outbox.isEmpty { let r = scooter.write(outbox.removeFirst()); if !r.isEmpty { session?.receive(r) } } }
        }
        let t = Counting()
        let s = Session(transport: t, key: OwnerKey(bytes: id), clock: { [unowned self] in self.now })
        t.session = s
        s.start(); t.pump()
        let afterLogin = t.statusReads
        s.receive(t.scooter.rideFrame()); t.pump()
        XCTAssertEqual(t.statusReads, afterLogin)          // not due yet
        // With no timer at all, a reply that arrives after the interval brings the next poll.
        now += Session.defaultPollIntervalMs
        s.receive(t.scooter.rideFrame()); t.pump()
        XCTAssertEqual(t.statusReads, afterLogin + 1)
    }
}

final class KeyOfferTests: XCTestCase {
    let ut5 = SavedScooter(peripheralID: "AAAA", address: "112233445566", serial: "N2538000US1", modelID: 25382, name: "UT5 MAX")
    let st3 = SavedScooter(peripheralID: "BBBB", address: nil, serial: "N2345000US1", modelID: 23452, name: "ST3 Pro")

    func testMatchesByAddressThenIdentifier() {
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "ZZZZ", address: "112233445566", saved: [ut5, st3]), .saved(ut5))
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "BBBB", address: "AABBCCDDEEFF", saved: [ut5, st3]), .saved(st3))
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "BBBB", address: nil, saved: [ut5, st3]), .saved(st3))
    }

    func testUnknownScooterNeedsConfirmation() {
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "CCCC", address: "010203040506", saved: [ut5, st3]), .needsConfirmation)
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "CCCC", address: nil, saved: []), .needsConfirmation)
    }

    func testContradictingAddressIsRefused() {
        if case .refused = KeyOfferPolicy.decide(peripheralID: "AAAA", address: "665544332211", saved: [ut5, st3]) {} else {
            XCTFail("a saved identifier with a different address must not get the key")
        }
    }

    func testRememberReplacesBySerialAndFreesIdentifiers() {
        let moved = SavedScooter(peripheralID: "AAAA", address: nil, serial: "N2345000US1", modelID: 23452, name: "ST3 Pro")
        let out = KeyOfferPolicy.remember(moved, in: [ut5, st3])
        XCTAssertEqual(out.count, 2)
        XCTAssertEqual(out.first { $0.serial == "N2538000US1" }?.peripheralID, "")
        XCTAssertEqual(out.first { $0.serial == "N2345000US1" }?.peripheralID, "AAAA")
    }

    func testAdvertisementAddressAndScooterFilter() {
        let ad = AdvertisementParser.fromManufacturerData([0x01, 0x9C, 0x5B, 1, 2, 3, 4, 5, 6])!   // 23452
        XCTAssertEqual(ad.productID, 23452)
        XCTAssertEqual(ad.addressHex, "010203040506")
        XCTAssertTrue(AdvertisementParser.isScooter(name: "My scooter", advertisesService: false, advertisement: ad))
        XCTAssertFalse(AdvertisementParser.isScooter(name: "Headphones", advertisesService: false,
                                                     advertisement: AdvertisementParser.fromManufacturerData([0x4C, 0x00, 0x10])))
        // The iOS company-ID split gives the same result.
        let split = AdvertisementParser.fromIOSManufacturerData(companyID: 0x9C01, payload: [0x5B, 1, 2, 3, 4, 5, 6])!
        XCTAssertEqual(split, ad)
    }
}

/// The handlebar PIN workflow: exact frame format (from the official app), validation, gate, and that the
/// PIN is never read back.
final class PinTests: XCTestCase {
    let id: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    var now: Int64 = 1_000

    final class Delegate: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        func session(_ s: Session, didChangeState state: SessionState) {}
        func session(_ s: Session, didUpdate readings: Readings) {}
        func session(_ s: Session, didFinish change: ChangeOutcome) { outcomes.append(change) }
    }

    private func connect() -> (Session, LoopbackTransport, Delegate) {
        let loop = LoopbackTransport(scooter: FakeScooter(ownerIdentity: id))
        let s = Session(transport: loop, key: OwnerKey(bytes: id), modelID: 23452, clock: { [unowned self] in self.now })
        let d = Delegate(); s.delegate = d; loop.session = s
        s.start(); loop.pump()
        return (s, loop, d)
    }
    private func stopped(_ s: Session, _ loop: LoopbackTransport) { s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump() }

    func testSetPinFrameFormat() throws {
        // [55 AA][00][63][06][01 01 0d 0d 0d 0d][sum][FE FD]; digits are raw 0-9, not ASCII.
        let f = try NaveeProtocol.setPin([1, 2, 3, 4])
        XCTAssertEqual(Array(f.prefix(5)), [0x55, 0xAA, 0x00, 0x63, 0x06])
        XCTAssertEqual(Array(f[5..<11]), [1, 1, 1, 2, 3, 4])
        XCTAssertEqual(Array(f.suffix(2)), [0xFE, 0xFD])
        XCTAssertEqual(NaveeProtocol.clearPin()[5..<11].map { $0 }, [0, 0, 0, 0, 0, 0])
    }

    func testPinValidation() {
        XCTAssertThrowsError(try NaveeProtocol.setPin([1, 2, 3]))       // too short
        XCTAssertThrowsError(try NaveeProtocol.setPin([1, 2, 3, 10]))   // digit > 9
        XCTAssertNoThrow(try NaveeProtocol.setPin([0, 0, 0, 0]))
        // The PIN opcode is not reachable through the generic settings writer.
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x63, [1, 1, 1, 2, 3, 4]))
    }

    func testSetPinGoesThroughGateAndIsAcknowledged() {
        let (s, loop, d) = connect()
        XCTAssertEqual(s.setPin([1, 2, 3, 4]), .noMotionReport)   // needs a "stopped" report first
        stopped(s, loop)
        XCTAssertEqual(s.refusal(SettingsCatalog.setting("lock")!, 1), nil)
        XCTAssertNil(s.setPin([1, 2, 3, 4])); loop.pump()
        XCTAssertEqual(d.outcomes, [.acknowledged(key: "pin", value: 0)])
        XCTAssertEqual(loop.scooter.pin, [1, 2, 3, 4])
        // No value is ever read back for the PIN (nothing in readings exposes it).
        XCTAssertNil(s.store.readings.value(forReadback: "pin"))
    }

    func testSetPinRefusedWhileMoving() {
        let (s, loop, _) = connect()
        stopped(s, loop)
        loop.scooter.demo.riding = true
        for _ in 0..<5 { loop.scooter.tick() }
        s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump()
        XCTAssertEqual(s.setPin([1, 2, 3, 4]), .moving)
    }

    func testBadDigitsRefused() {
        let (s, loop, _) = connect()
        stopped(s, loop)
        XCTAssertEqual(s.setPin([1, 2, 3]), .outOfRange)
        XCTAssertEqual(s.setPin([1, 2, 3, 99]), .outOfRange)
    }

    func testClearPin() {
        let (s, loop, d) = connect()
        stopped(s, loop)
        XCTAssertNil(s.setPin([5, 5, 5, 5])); loop.pump()
        stopped(s, loop)
        XCTAssertNil(s.clearPin()); loop.pump()
        XCTAssertNil(loop.scooter.pin)
        XCTAssertEqual(d.outcomes.last, .acknowledged(key: "pin_off", value: 0))
    }
}

/// Release / unbind: the exact frame, that it's off the generic path, gated, and acknowledged.
final class ReleaseTests: XCTestCase {
    let id: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    var now: Int64 = 1_000

    final class Delegate: SessionDelegate {
        var outcomes: [ChangeOutcome] = []
        func session(_ s: Session, didChangeState state: SessionState) {}
        func session(_ s: Session, didUpdate readings: Readings) {}
        func session(_ s: Session, didFinish change: ChangeOutcome) { outcomes.append(change) }
    }
    private func connect() -> (Session, LoopbackTransport, Delegate) {
        let loop = LoopbackTransport(scooter: FakeScooter(ownerIdentity: id))
        let s = Session(transport: loop, key: OwnerKey(bytes: id), modelID: 23452, clock: { [unowned self] in self.now })
        let d = Delegate(); s.delegate = d; loop.session = s
        s.start(); loop.pump()
        return (s, loop, d)
    }
    private func stopped(_ s: Session, _ loop: LoopbackTransport) { s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump() }

    func testReleaseFrame() {
        XCTAssertEqual(NaveeProtocol.release(), [0x55, 0xAA, 0x00, 0x50, 0x01, 0x01, 0x51, 0xFE, 0xFD])
        // Not reachable through the generic writers.
        XCTAssertThrowsError(try NaveeProtocol.write(0x50, [1]))
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x50, [1]))
    }

    func testReleaseIsGatedAndAcknowledged() {
        let (s, loop, d) = connect()
        XCTAssertEqual(s.release(), .noMotionReport)
        stopped(s, loop)
        XCTAssertNil(s.release()); loop.pump()
        XCTAssertEqual(d.outcomes, [.acknowledged(key: "release", value: 0)])
        XCTAssertTrue(loop.scooter.released)
    }

    func testReleaseRefusedWhileMoving() {
        let (s, loop, _) = connect()
        stopped(s, loop)
        loop.scooter.demo.riding = true
        for _ in 0..<5 { loop.scooter.tick() }
        s.receive(loop.scooter.rideFrame()); s.poll(); loop.pump()
        XCTAssertEqual(s.release(), .moving)
    }
}
