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

    // NAVEE's schedules (from the manuals' maintenance tables).

    func testST3ProScheduleFromItsManual() {
        let s = NaveeMaintenanceSchedule.schedule(forAdvertisedID: 23452)
        XCTAssertEqual(s.manual, "ST3 Pro")
        XCTAssertEqual(s.storageChargeDays, 60)
        // Tubeless: no pressure row. Has the disc brake caliper row.
        XCTAssertFalse(s.items.contains(NaveeMaintenanceSchedule.tirePressure))
        XCTAssertTrue(s.items.contains(NaveeMaintenanceSchedule.caliperScrews))
        XCTAssertEqual(s.items.count, 7)
        XCTAssertEqual(s.items.first, NaveeMaintenanceSchedule.treadWear)
    }

    func testTubedModelsGetMonthlyPressure() {
        let s = NaveeMaintenanceSchedule.schedule(forSlug: "v25series")
        XCTAssertEqual(s.items.first, NaveeMaintenanceSchedule.tirePressure)
        XCTAssertEqual(s.items.first?.everyDays, 30)
        XCTAssertEqual(s.storageChargeDays, 30)
        XCTAssertTrue(NaveeMaintenanceSchedule.schedule(forSlug: "v40series").items.contains(NaveeMaintenanceSchedule.caliperScrews))
    }

    func testModelsWithoutAManualGetTheSharedCore() {
        let s = NaveeMaintenanceSchedule.schedule(forAdvertisedID: 25382)   // UT5 MAX: quick guide only
        XCTAssertTrue(s.basedOnOtherModels)
        XCTAssertEqual(s.items.count, 6)
        XCTAssertFalse(s.items.contains(NaveeMaintenanceSchedule.tirePressure))
        XCTAssertTrue(NaveeMaintenanceSchedule.schedule(forSlug: nil).basedOnOtherModels)
    }

    func testEveryItemIsAValidReminder() {
        for slug in ["st3", "gt3max", "s40", "v40series", "k100", "nope"] {
            for item in NaveeMaintenanceSchedule.schedule(forSlug: slug).items {
                XCTAssertTrue(MaintenanceReminder(serial: "S", title: item.title, everyKm: item.everyKm,
                                                  everyDays: item.everyDays, sinceKm: 0, sinceDate: t0).isValid)
            }
        }
    }
}
