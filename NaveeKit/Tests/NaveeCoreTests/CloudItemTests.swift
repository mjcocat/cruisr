import XCTest
@testable import NaveeCore

final class CloudItemTests: XCTestCase {
    func testRecordNamesRoundTrip() {
        let u = UUID()
        for item in [CloudItem.ride("20261203-181500"), .charge("20261203-220102"), .reminder(u), .scooter("N3ST0012345")] {
            XCTAssertEqual(CloudItem(recordName: item.recordName), item)
        }
        XCTAssertEqual(CloudItem.ride("x").recordName, "ride.x")
        XCTAssertEqual(CloudItem.reminder(u).recordType, "Reminder")
    }

    func testRejectsUnknownNames() {
        XCTAssertNil(CloudItem(recordName: "photo.1"))
        XCTAssertNil(CloudItem(recordName: "ride."))
        XCTAssertNil(CloudItem(recordName: "reminder.not-a-uuid"))
    }

    private func scooter(_ serial: String, name: String = "ST3 Pro", pid: String = "AAAA", shared: Bool = false) -> SavedScooter {
        SavedScooter(peripheralID: pid, address: "AABBCCDDEEFF", serial: serial, modelID: 23452, name: name, shared: shared)
    }

    func testForCloudDropsPhoneOnlyFields() {
        let c = scooter("S1").forCloud
        XCTAssertEqual(c.peripheralID, "")
        XCTAssertNil(c.address)
        XCTAssertEqual(c.name, "ST3 Pro")
    }

    func testMergeKeepsLocalIdentifierAndTakesName() {
        let local = [scooter("S1", pid: "LOCAL")]
        let merged = SavedScooter.merging(scooter("S1", name: "Blue", pid: "", shared: true), into: local)
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].peripheralID, "LOCAL")
        XCTAssertEqual(merged[0].name, "Blue")
        XCTAssertFalse(merged[0].shared)
    }

    func testMergeAddsNewScooterWithoutIdentifier() {
        let merged = SavedScooter.merging(scooter("S2", pid: "OTHER"), into: [scooter("S1")])
        XCTAssertEqual(merged.map(\.serial), ["S1", "S2"])
        XCTAssertEqual(merged[1].peripheralID, "")
    }

    func testCloudChangesIgnorePhoneOnlyFields() {
        let old = [scooter("S1"), scooter("S2")]
        var new = old
        new[0].peripheralID = "CHANGED"           // reconnect under a new identifier: nothing to sync
        new[1].name = "Renamed"
        new.append(scooter("S3"))
        let c = SavedScooter.cloudChanges(from: old, to: new)
        XCTAssertEqual(c.saved, ["S2", "S3"])
        XCTAssertEqual(c.removed, [])
        XCTAssertEqual(SavedScooter.cloudChanges(from: old, to: [old[1]]).removed, ["S1"])
    }
}
