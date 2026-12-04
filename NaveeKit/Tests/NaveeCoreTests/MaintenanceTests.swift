import XCTest
@testable import NaveeCore

final class MaintenanceTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }

    func testDistanceDue() {
        var r = MaintenanceReminder(serial: "S", title: "Brakes", everyKm: 300, everyDays: nil, sinceKm: 1000, sinceDate: t0)
        XCTAssertEqual(r.status(odometerKm: 1100, now: t0, calendar: cal).kmLeft, 200)
        XCTAssertFalse(r.status(odometerKm: 1100, now: t0, calendar: cal).isDue)
        XCTAssertTrue(r.status(odometerKm: 1300, now: t0, calendar: cal).isDue)
        r.markDone(odometerKm: 1310, now: t0)
        XCTAssertEqual(r.status(odometerKm: 1310, now: t0, calendar: cal).kmLeft, 300)
        // An odometer that went backwards (reset) never counts as negative distance.
        XCTAssertEqual(r.status(odometerKm: 5, now: t0, calendar: cal).kmLeft, 300)
    }

    func testTimeDueAndWhicheverFirst() {
        let r = MaintenanceReminder(serial: "S", title: "Tires", everyKm: 1000, everyDays: 14, sinceKm: 0, sinceDate: t0)
        let s = r.status(odometerKm: 10, now: t0.addingTimeInterval(13 * 86400), calendar: cal)
        XCTAssertFalse(s.isDue)
        XCTAssertEqual(s.dueDate, t0.addingTimeInterval(14 * 86400))
        XCTAssertTrue(r.status(odometerKm: 10, now: t0.addingTimeInterval(14 * 86400), calendar: cal).isDue)
        XCTAssertTrue(r.status(odometerKm: 1000, now: t0, calendar: cal).isDue)
    }

    func testDistanceStartsAtFirstReading() {
        var r = MaintenanceReminder(serial: "S", title: "Brakes", everyKm: 300, everyDays: nil, sinceKm: nil, sinceDate: t0)
        XCTAssertNil(r.status(odometerKm: nil, now: t0).kmLeft)
        XCTAssertTrue(r.adopt(odometerKm: 420))
        XCTAssertFalse(r.adopt(odometerKm: 500))
        XCTAssertEqual(r.status(odometerKm: 500, now: t0).kmLeft, 220)
    }

    func testValidity() {
        XCTAssertFalse(MaintenanceReminder(serial: "S", title: "  ", everyKm: 10, everyDays: nil, sinceKm: 0, sinceDate: t0).isValid)
        XCTAssertFalse(MaintenanceReminder(serial: "S", title: "X", everyKm: 0, everyDays: nil, sinceKm: 0, sinceDate: t0).isValid)
        XCTAssertTrue(MaintenanceReminder(serial: "S", title: "X", everyKm: nil, everyDays: 7, sinceKm: nil, sinceDate: t0).isValid)
    }
}
