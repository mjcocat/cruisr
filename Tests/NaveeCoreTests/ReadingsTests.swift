import XCTest
@testable import NaveeCore

/// Decoder fixtures adapted from Volt's TelemetryTest.java.
final class ReadingsTests: XCTestCase {
    private func frame(_ cmd: UInt8, _ payload: [UInt8]) -> NaveeProtocol.Frame {
        try! NaveeProtocol.parse(NaveeProtocol.encode(cmd: cmd, data: [0] + payload, lengthPresent: true, flag: 0))
    }
    private func le(_ d: inout [UInt8], _ off: Int, _ value: UInt64, _ len: Int) {
        for i in 0..<len { d[off + i] = UInt8((value >> (8 * i)) & 0xFF) }
    }
    private func be(_ d: inout [UInt8], _ off: Int, _ value: UInt64, _ len: Int) {
        for i in 0..<len { d[off + len - 1 - i] = UInt8((value >> (8 * i)) & 0xFF) }
    }

    func testBatteryUnitsEndianAndSigns() {
        var b = [UInt8](repeating: 0, count: 36)
        b[1] = 67
        le(&b, 2, 52345, 4)          // 52.345 V
        le(&b, 6, 0x800004d2, 4)     // sign-magnitude: 1234 mA, negative bit set → -1.234 A
        b[10] = 97
        b[11] = 0x85                 // sign-magnitude temp: -5 °C
        be(&b, 13, 0x1234, 2)        // cycles LE actually... Volt uses LE16 here
        // charge cycles are little-endian in Volt; rewrite:
        b[13] = 0x34; b[14] = 0x12
        be(&b, 23, 1350, 2)          // rated capacity BE16 hundredths → 13.5 Ah

        let store = ReadingStore()
        store.accept(frame(0x72, b), nowMs: 120)
        let r = store.readings
        XCTAssertEqual(r.batteryPercent, 67)
        XCTAssertEqual(r.voltage!, 52.345, accuracy: 1e-6)
        XCTAssertEqual(r.current!, -1.234, accuracy: 1e-6)
        XCTAssertEqual(r.power!, -64.59373, accuracy: 1e-3)
        XCTAssertEqual(r.temperature!, -5, accuracy: 1e-6)
        XCTAssertEqual(r.batteryHealthPercent, 97)
        XCTAssertEqual(r.chargeCycles, 0x1234)
        XCTAssertEqual(r.ratedCapacityAh!, 13.5, accuracy: 1e-6)
    }

    func testRejectedAndOlderSamplesDoNotCorrupt() {
        // Battery payload is [batteryStatus, percent, …]; percent sits at data offset 1.
        let store = ReadingStore()
        store.accept(frame(0x72, [0, 54]), nowMs: 20)
        XCTAssertEqual(store.readings.batteryPercent, 54)
        // Rejected (nonzero status) frame: ignored.
        let bad = try! NaveeProtocol.parse(NaveeProtocol.encode(cmd: 0x72, data: [7, 0, 99], lengthPresent: true, flag: 0))
        store.accept(bad, nowMs: 30)
        XCTAssertEqual(store.readings.batteryPercent, 54)
        // Invalid percentage (>100): ignored.
        store.accept(frame(0x72, [0, 255]), nowMs: 50)
        XCTAssertEqual(store.readings.batteryPercent, 54)
        // Older timestamp: ignored.
        store.accept(frame(0x72, [0, 80]), nowMs: 15)
        XCTAssertEqual(store.readings.batteryPercent, 54)
        // A real reported zero at a newer time: kept.
        store.accept(frame(0x72, [0, 0]), nowMs: 60)
        XCTAssertEqual(store.readings.batteryPercent, 0)
    }

    func testSignStateCorrectsCurrentWithoutReaging() {
        var b = [UInt8](repeating: 0, count: 24)
        b[1] = 50
        le(&b, 6, 1800, 4)   // +1.8 A
        b[11] = 7
        let store = ReadingStore()
        store.accept(frame(0x72, b), nowMs: 100)
        XCTAssertEqual(store.readings.current!, 1.8, accuracy: 1e-6)
        store.accept(frame(0x79, [1, 1]), nowMs: 200)  // both negative
        XCTAssertEqual(store.readings.current!, -1.8, accuracy: 1e-6)
        XCTAssertEqual(store.readings.temperature!, -7, accuracy: 1e-6)
    }

    func testRideV1ExtendedOdometer() {
        var ride = [UInt8](repeating: 0, count: 18)
        ride[0] = 89
        le(&ride, 2, 247, 2)       // 24.7 km/h
        ride[4] = 29               // range
        le(&ride, 5, 53, 2)        // 5.3 km trip
        ride[7] = 19
        le(&ride, 8, 303, 2)       // max 30.3
        le(&ride, 10, 171, 2)      // avg 17.1
        le(&ride, 12, 65000, 2)
        le(&ride, 14, 12345678, 4) // extended odometer wins → 1234567.8 km
        let store = ReadingStore()
        store.accept(frame(0x92, ride), nowMs: 20)
        let r = store.readings
        XCTAssertEqual(r.speedKmh!, 24.7, accuracy: 1e-6)
        XCTAssertEqual(r.tripKm!, 5.3, accuracy: 1e-6)
        XCTAssertEqual(r.maxSpeedKmh!, 30.3, accuracy: 1e-6)
        XCTAssertEqual(r.avgSpeedKmh!, 17.1, accuracy: 1e-6)
        XCTAssertEqual(r.odometerKm!, 1234567.8, accuracy: 1e-3)
    }

    func testSettingsOffsets() {
        var s = [UInt8](repeating: 0, count: 32)
        s[2] = 1          // locked
        s[7] = 1          // metric
        s[31] = 85        // charge limit
        s[13] = 1         // proximity key on
        let store = ReadingStore()
        store.accept(frame(0x70, s), nowMs: 200)
        XCTAssertEqual(store.readings.locked, true)
        XCTAssertEqual(store.readings.metricUnits, true)
        XCTAssertEqual(store.readings.chargeLimitPercent, 85)
        XCTAssertEqual(store.readings.proximityKeyRaw, 1)
    }

    func testDriveModeLabels() {
        XCTAssertEqual(DriveMode.label(productID: 2538, code: 11), "WALK")
        XCTAssertEqual(DriveMode.label(productID: 2538, code: 2), "ECO")
        XCTAssertEqual(DriveMode.label(productID: 23452, code: 2), "DRIVE")
        XCTAssertEqual(DriveMode.label(productID: 2538, code: 5), "5 (raw)")
        XCTAssertEqual(DriveMode.label(productID: -1, code: 11), "11 (raw)")
    }
}
