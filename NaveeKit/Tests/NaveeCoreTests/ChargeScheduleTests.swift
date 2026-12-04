import XCTest
@testable import NaveeCore

final class ChargeScheduleTests: XCTestCase {
    /// Volt's OemControlsTest vector: setChargeStart(1700002800, 0).
    func testChargeStartFrameMatchesVolt() throws {
        let f = try NaveeProtocol.localTime(selector: 3, unixSeconds: 1_700_002_800, tzOffsetSeconds: 0)
        XCTAssertEqual(Hex.encode(f).lowercased(), "55aa006f05036553fbf019fefd")
        // The clock uses selector 6 with the same encoding.
        let c = try NaveeProtocol.localTime(selector: 6, unixSeconds: 0x0102_0304, tzOffsetSeconds: 0)
        XCTAssertEqual(Array(c[4...9]), [5, 6, 1, 2, 3, 4])
        XCTAssertThrowsError(try NaveeProtocol.localTime(selector: 4, unixSeconds: 1_700_000_000, tzOffsetSeconds: 0))
        XCTAssertThrowsError(try NaveeProtocol.localTime(selector: 3, unixSeconds: 1_700_000_000, tzOffsetSeconds: 19 * 3600))
        // Not reachable through the generic settings writer (5-byte payload).
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x6f, [3, 1, 2, 3, 4]))
    }

    private func ready(modelID: Int) -> (Session, SettingsRoundTripTests.Loop) {
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        let loop = SettingsRoundTripTests.Loop(FakeScooter(ownerIdentity: id))
        let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: modelID)
        loop.session = session
        session.start(); loop.pump()
        session.receive(loop.scooter.rideFrame())
        session.poll(); loop.pump()
        return (session, loop)
    }

    func testSetStartAndTurnOnUT5() {
        let (session, loop) = ready(modelID: 25382)
        let now: Int64 = 1_800_000_000, start = now + 3 * 3600, tz = -6 * 3600
        XCTAssertNil(session.setChargeStart(unixSeconds: start, tzOffsetSeconds: tz, nowUnixSeconds: now))
        loop.pump()
        XCTAssertEqual(session.store.readings.chargeStartLocal, Int(start) + tz)

        session.receive(loop.scooter.rideFrame()); session.poll(); loop.pump()
        XCTAssertNil(session.change(SettingsCatalog.setting("timed_charging")!, to: 1))
        loop.pump()
        XCTAssertEqual(session.store.readings.timedChargingRaw, 1)
    }

    func testRefusals() {
        let (session, _) = ready(modelID: 25382)
        let now: Int64 = 1_800_000_000
        XCTAssertEqual(session.setChargeStart(unixSeconds: now - 60, tzOffsetSeconds: 0, nowUnixSeconds: now), .outOfRange)
        XCTAssertEqual(session.setChargeStart(unixSeconds: now + 49 * 3600, tzOffsetSeconds: 0, nowUnixSeconds: now), .outOfRange)
        // The official app doesn't offer scheduled charging on the ST3 Pro.
        let (st3, _) = ready(modelID: 23452)
        XCTAssertEqual(st3.setChargeStart(unixSeconds: now + 3600, tzOffsetSeconds: 0, nowUnixSeconds: now), .notOffered)
        XCTAssertFalse(SettingsCatalog.forModel(23452).contains { $0.key == "timed_charging" })
    }
}
