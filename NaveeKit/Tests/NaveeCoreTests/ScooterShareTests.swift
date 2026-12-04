import XCTest
@testable import NaveeCore

final class ScooterShareTests: XCTestCase {
    let scooter = SavedScooter(peripheralID: "A1B2", address: "aabbccddeeff", serial: " N7ST3P0001 ", modelID: 23452, name: "Mike's ST3")
    let key = OwnerKey(hex: "886B33AF01C2")!
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testRoundTripThroughLink() throws {
        let share = ScooterShare(scooter: scooter, key: key, now: now)
        let url = share.url
        XCTAssertEqual(url.scheme, "cruisr")
        XCTAssertEqual(url.host, "share")
        XCTAssertNil(url.query, "the payload stays in the fragment")
        let back = try ScooterShare.parse(url, now: now.addingTimeInterval(60))
        XCTAssertEqual(back, share)
        XCTAssertEqual(back.ownerKey, key)
        let saved = back.savedScooter
        XCTAssertTrue(saved.shared)
        XCTAssertEqual(saved.serial, "N7ST3P0001")
        XCTAssertEqual(saved.address, "AABBCCDDEEFF")
        XCTAssertEqual(saved.peripheralID, "", "CoreBluetooth identifiers don't carry between phones")
    }

    func testParsesLinkInsidePastedMessage() throws {
        let link = ScooterShare(scooter: scooter, key: key, now: now).url.absoluteString
        let text = "Here's the scooter: \(link) — open it in Cruisr"
        XCTAssertEqual(try ScooterShare.parse(text, now: now).serial, "N7ST3P0001")
    }

    func testExpires() {
        let share = ScooterShare(scooter: scooter, key: key, now: now)
        XCTAssertThrowsError(try ScooterShare.parse(share.url, now: now.addingTimeInterval(ScooterShare.defaultLifetime + 1))) {
            XCTAssertEqual($0 as? ScooterShare.ParseError, .expired)
        }
    }

    func testRejectsJunk() {
        XCTAssertThrowsError(try ScooterShare.parse("https://example.com", now: now)) {
            XCTAssertEqual($0 as? ScooterShare.ParseError, .notAShare)
        }
        XCTAssertThrowsError(try ScooterShare.parse("cruisr://share#notbase64!!", now: now)) {
            XCTAssertEqual($0 as? ScooterShare.ParseError, .unreadable)
        }
        var bad = ScooterShare(scooter: scooter, key: key, now: now); bad.key = "123"
        XCTAssertThrowsError(try ScooterShare.parse(bad.url, now: now)) {
            XCTAssertEqual($0 as? ScooterShare.ParseError, .badKey)
        }
        var newer = ScooterShare(scooter: scooter, key: key, now: now); newer.v = 99
        XCTAssertThrowsError(try ScooterShare.parse(newer.url, now: now)) {
            XCTAssertEqual($0 as? ScooterShare.ParseError, .newerVersion)
        }
    }

    func testSharedFlagSurvivesReconnectAndOldListsDecode() throws {
        let shared = ScooterShare(scooter: scooter, key: key, now: now).savedScooter
        // Reconnecting saves a fresh SavedScooter (no shared flag): the flag must stay.
        let reconnected = SavedScooter(peripheralID: "NEW-ID", address: "AABBCCDDEEFF", serial: "N7ST3P0001", modelID: 23452, name: "Mike's ST3")
        let list = KeyOfferPolicy.remember(reconnected, in: [shared])
        XCTAssertEqual(list.count, 1)
        XCTAssertTrue(list[0].shared)
        XCTAssertEqual(list[0].peripheralID, "NEW-ID")

        let old = #"[{"peripheralID":"X","serial":"S1","modelID":25382,"name":"UT5"}]"#
        let decoded = try JSONDecoder().decode([SavedScooter].self, from: Data(old.utf8))
        XCTAssertFalse(decoded[0].shared)
    }

    /// A shared scooter is found by its advertised address before it has a CoreBluetooth identifier here.
    func testSharedScooterMatchesByAddress() {
        let shared = ScooterShare(scooter: scooter, key: key, now: now).savedScooter
        if case .saved(let s) = KeyOfferPolicy.decide(peripheralID: "SOME-UUID", address: "aabbccddeeff", saved: [shared]) {
            XCTAssertTrue(s.shared)
        } else { XCTFail("expected a match by address") }
        // An empty identifier must never match another empty one.
        let other = SavedScooter(peripheralID: "", address: nil, serial: "S2", modelID: 25382, name: "UT5", shared: true)
        XCTAssertEqual(KeyOfferPolicy.decide(peripheralID: "", address: nil, saved: [other]), .needsConfirmation)
    }
}
