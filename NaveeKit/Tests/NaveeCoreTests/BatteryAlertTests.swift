import XCTest
@testable import NaveeCore

final class BatteryAlertTests: XCTestCase {
    func testChargeAlertOncePerCharge() {
        var t = BatteryAlertTracker(chargeLevel: 80, lowLevel: nil)
        XCTAssertNil(t.update(percent: 70, charging: true, at: 0))
        XCTAssertNil(t.update(percent: 79, charging: true, at: 60))
        XCTAssertEqual(t.update(percent: 80, charging: true, at: 120), .charged(80))
        XCTAssertNil(t.update(percent: 81, charging: true, at: 180))
        // Unplugged briefly (under three minutes): same charge, no repeat.
        XCTAssertNil(t.update(percent: 81, charging: false, at: 200))
        XCTAssertNil(t.update(percent: 82, charging: true, at: 260))
        // A new charge later alerts again.
        XCTAssertNil(t.update(percent: 60, charging: false, at: 5000))
        XCTAssertNil(t.update(percent: 61, charging: true, at: 6000))
        XCTAssertEqual(t.update(percent: 80, charging: true, at: 7000), .charged(80))
    }

    func testFullCountsNinetyNineAndAlreadyPastDoesntAlert() {
        var t = BatteryAlertTracker(chargeLevel: 100, lowLevel: nil)
        XCTAssertNil(t.update(percent: 95, charging: true, at: 0))
        XCTAssertEqual(t.update(percent: 99, charging: true, at: 60), .charged(100))
        var u = BatteryAlertTracker(chargeLevel: 80, lowLevel: nil)
        XCTAssertNil(u.update(percent: 85, charging: true, at: 0))
        XCTAssertNil(u.update(percent: 90, charging: true, at: 60))
    }

    func testLowAlertWithHysteresis() {
        var t = BatteryAlertTracker(chargeLevel: nil, lowLevel: 20)
        XCTAssertNil(t.update(percent: 22, charging: false, at: 0))
        XCTAssertEqual(t.update(percent: 20, charging: false, at: 10), .low(20))
        XCTAssertNil(t.update(percent: 21, charging: false, at: 20))
        XCTAssertNil(t.update(percent: 19, charging: false, at: 30))   // wobble: no repeat
        XCTAssertNil(t.update(percent: 26, charging: true, at: 40))    // charged back above 25
        XCTAssertNil(t.update(percent: 21, charging: false, at: 5000))
        XCTAssertEqual(t.update(percent: 20, charging: false, at: 5010), .low(20))
        // First reading already low (just connected): no alert, nothing crossed.
        var u = BatteryAlertTracker(chargeLevel: nil, lowLevel: 20)
        XCTAssertNil(u.update(percent: 12, charging: false, at: 0))
    }
}
