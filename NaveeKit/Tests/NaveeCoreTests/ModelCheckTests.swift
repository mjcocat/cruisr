import XCTest
@testable import NaveeCore

final class ModelCheckTests: XCTestCase {
    /// A scooter notification with a standard checksum.
    private func notification(_ cmd: UInt8, _ data: [UInt8]) -> [UInt8] {
        let head: [UInt8] = [0x55, 0xAA, 0x00, cmd, UInt8(data.count)] + data
        return head + [NaveeProtocol.checksum(head[...]), 0xFE, 0xFD]
    }

    func testOwnerKeyNeverRecorded() throws {
        let identity: [UInt8] = Array(repeating: 0xAB, count: 6)
        let auth = try NaveeProtocol.auth(identity: identity, keyIndex: 1, role: 0)
        let cap = ModelCheck.FrameCapture(startMs: 0)
        cap.record(outgoing: true, auth, nowMs: 5)
        XCTAssertEqual(cap.entries.first?.note, "redacted")
        XCTAssertNil(cap.entries.first?.hex)
        let json = String(decoding: try JSONEncoder().encode(cap.entries), as: UTF8.self)
        XCTAssertFalse(json.lowercased().contains("abababababab"))
    }

    func testSerialAndPinRepliesRedacted() {
        let cap = ModelCheck.FrameCapture(startMs: 0)
        let serial = Array("N2418000US1234567".utf8)
        cap.record(outgoing: false, notification(0x74, [0x00] + serial), nowMs: 1)
        cap.record(outgoing: false, notification(0x7a, [0x00, 1, 1, 2, 3, 4]), nowMs: 2)
        XCTAssertEqual(cap.entries.map(\.note), ["redacted", "redacted"])
        XCTAssertEqual(cap.entries.map(\.cmd), [0x74, 0x7a])
    }

    func testTelemetryKeptAndSplitNotificationsJoined() {
        let cap = ModelCheck.FrameCapture(startMs: 100)
        let n = notification(0x70, [0x00, 0x03, 0x00])
        cap.record(outgoing: false, Array(n.prefix(4)), nowMs: 110)   // first half: can't be checked yet
        cap.record(outgoing: false, Array(n.dropFirst(4)), nowMs: 111)
        XCTAssertEqual(cap.entries.count, 2)
        XCTAssertEqual(cap.entries[0].note, "unparsed")
        XCTAssertNil(cap.entries[0].hex)
        XCTAssertEqual(cap.entries[1].cmd, 0x70)
        XCTAssertEqual(cap.entries[1].hex, "0070000300")
        XCTAssertEqual(cap.entries[1].t, 11)
    }

    func testCaptureIsBounded() {
        let cap = ModelCheck.FrameCapture(startMs: 0)
        let read = try! NaveeProtocol.read(0x70)
        for i in 0..<(ModelCheck.maxFrames + 5) { cap.record(outgoing: true, read, nowMs: Int64(i)) }
        XCTAssertEqual(cap.entries.count, ModelCheck.maxFrames)
        XCTAssertEqual(cap.dropped, 5)
    }

    func testSnapshotLeavesOutSerialAndPin() {
        var r = Readings()
        r.serial = "N2418000US1234567"; r.pinEnabled = true; r.pinConfigured = true
        r.batteryPercent = 80; r.drivingModeRaw = 2; r.meterVersion = "2.0.4.6"
        let s = ModelCheck.snapshot(r, step: "idle", t: 0)
        XCTAssertEqual(s.values["batteryPercent"], "80")
        XCTAssertEqual(s.values["drivingModeRaw"], "2")
        XCTAssertNil(s.values["serial"]); XCTAssertNil(s.values["pinEnabled"]); XCTAssertNil(s.values["pinConfigured"])
        XCTAssertNil(s.values["speedKmh"])   // not reported → absent
    }

    func testRegionOnly() {
        XCTAssertEqual(ModelCheck.region(fromSerial: "N2418000US1234567"), "US")
        XCTAssertEqual(ModelCheck.region(fromSerial: "n2418000es1234567"), "ES")
        XCTAssertNil(ModelCheck.region(fromSerial: "short"))
        XCTAssertNil(ModelCheck.region(fromSerial: nil))
    }

    func testReportCarriesNoSerial() throws {
        var r = Readings(); r.serial = "N2418000US1234567"; r.controllerVersion = "0.0.1.7"
        let report = ModelCheck.Report(reportID: "x", createdAt: "2026-12-04T00:00:00Z", app: ["version": "1.1"],
                                       advertisedID: 24182, testerModel: "GT3 Max", readings: r)
        XCTAssertEqual(report.catalogName, "GT3 Max")
        XCTAssertEqual(report.region, "US")
        XCTAssertEqual(report.firmware, ["controller": "0.0.1.7"])
        let json = String(decoding: try report.json(), as: UTF8.self)
        XCTAssertFalse(json.contains("1234567"))
    }

    func testControlsToTryAreSafeAndOffered() {
        XCTAssertEqual(ModelCheck.controlsToTry(modelID: 24182).map(\.key), ["turn_sound", "display_units", "auto_sensor"])
        XCTAssertEqual(ModelCheck.controlsToTry(modelID: 22131).map(\.key), ["display_units", "auto_sensor"])
        XCTAssertTrue(ModelCheck.controlsToTry(modelID: 99999).isEmpty)   // unknown model: nothing is changed
    }
}
