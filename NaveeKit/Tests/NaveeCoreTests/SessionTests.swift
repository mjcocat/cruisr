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
        session.setLocked(true); loop.pump()
        XCTAssertTrue(scooter.locked)
        session.setLocked(false); loop.pump()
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
