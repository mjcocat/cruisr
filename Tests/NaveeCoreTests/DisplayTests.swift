import XCTest
@testable import NaveeCore

final class ModelCatalogTests: XCTestCase {
    func testOwnerModels() {
        XCTAssertEqual(ModelCatalog.name(for: 25382), "UT5 MAX")
        XCTAssertEqual(ModelCatalog.name(for: 23452), "ST3 Pro")
        XCTAssertTrue(ModelCatalog.isOwnerModel(25382))
        XCTAssertTrue(ModelCatalog.isOwnerModel(23452))
        XCTAssertNil(ModelCatalog.model(for: 99999))
        XCTAssertEqual(ModelCatalog.name(for: 99999), "Unknown model (99999)")
    }

    func testDriveModeNormalization() {
        // UT5 MAX advertises 25382 but labels drive modes as product 2538.
        XCTAssertEqual(ModelCatalog.driveModeProduct(for: 25382), 2538)
        XCTAssertEqual(ModelCatalog.driveModeProduct(for: 25852), 2538)  // UT5 Ultra X shares the map
        XCTAssertEqual(ModelCatalog.driveModeProduct(for: 23452), 23452)
        XCTAssertEqual(ModelCatalog.driveModeProduct(for: 24182), 0)     // GT3 Max: labels stay raw
        // End to end: a UT5 MAX reporting mode 2 reads as ECO via the normalized product.
        XCTAssertEqual(DriveMode.label(productID: ModelCatalog.driveModeProduct(for: 25382), code: 2), "ECO")
        XCTAssertEqual(DriveMode.label(productID: ModelCatalog.driveModeProduct(for: 23452), code: 2), "DRIVE")
    }
}

final class ReadingsDisplayTests: XCTestCase {
    func testHeadlineOnlyShowsReportedRows() {
        var r = Readings()
        r.batteryPercent = 78
        r.locked = true
        r.drivingModeRaw = 2
        let rows = ReadingsDisplay.headline(r, advertisedID: 25382)
        XCTAssertEqual(rows.first, DisplayRow("Battery", "78%"))
        XCTAssertTrue(rows.contains(DisplayRow("Lock", "Locked")))
        XCTAssertTrue(rows.contains(DisplayRow("Drive mode", "ECO")))
        XCTAssertFalse(rows.contains(where: { $0.label == "Speed" }))  // speed not reported → no row
    }

    func testSectionsGroupAndFormat() {
        var r = Readings()
        r.batteryPercent = 67
        r.voltage = 36.5
        r.current = -1.5
        r.temperature = -5
        r.chargeLimitPercent = 90
        r.metricUnits = true
        r.serial = "A1B2C3D4E5F6G7H8"
        let sections = ReadingsDisplay.sections(r, advertisedID: 23452)
        let battery = sections.first { $0.title == "Battery" }!
        XCTAssertTrue(battery.rows.contains(DisplayRow("Voltage", "36.50 V")))
        XCTAssertTrue(battery.rows.contains(DisplayRow("Current", "-1.50 A")))
        XCTAssertTrue(battery.rows.contains(DisplayRow("Charge limit", "90%")))
        let settings = sections.first { $0.title == "Settings" }!
        XCTAssertTrue(settings.rows.contains(DisplayRow("Units", "Metric")))
        let device = sections.first { $0.title == "Device" }!
        XCTAssertTrue(device.rows.contains(DisplayRow("Serial", "A1B2C3D4E5F6G7H8")))
    }
}
