import XCTest
@testable import NaveeCore

final class PresenceTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func note(_ id: String, name: String = "", connected: Bool, sinceAgo: TimeInterval, beatAgo: TimeInterval,
              owner: Bool = false, scooter: String? = nil) -> PresenceNote {
        PresenceNote(phoneName: name, installID: id, connected: connected, since: now.addingTimeInterval(-sinceAgo),
                     heartbeat: now.addingTimeInterval(-beatAgo), isOwner: owner, scooterName: scooter)
    }

    func testAnotherPhoneConnectedNow() {
        let emma = note("emma", name: "Emma's iPhone", connected: true, sinceAgo: 600, beatAgo: 60)
        XCTAssertEqual(Presence.status([emma], me: "mike", now: now), .connected(emma))
    }

    func testOwnNoteIsIgnored() {
        let mine = note("mike", connected: true, sinceAgo: 60, beatAgo: 10)
        XCTAssertNil(Presence.status([mine], me: "mike", now: now))
    }

    func testConnectedWithoutRecentHeartbeatIsOnlyLast() {
        // The app was closed without saying it let go: not trusted as connected after 12 minutes.
        let emma = note("emma", connected: true, sinceAgo: 3600, beatAgo: 20 * 60)
        XCTAssertEqual(Presence.status([emma], me: "mike", now: now), .last(emma))
    }

    func testLatestDisconnectWins() {
        let emma = note("emma", connected: false, sinceAgo: 3600, beatAgo: 3600)
        let sam = note("sam", connected: false, sinceAgo: 600, beatAgo: 600)
        XCTAssertEqual(Presence.status([emma, sam], me: "mike", now: now), .last(sam))
    }

    func testOldNotesAreDropped() {
        let emma = note("emma", connected: false, sinceAgo: 2 * 86400, beatAgo: 2 * 86400)
        XCTAssertNil(Presence.status([emma], me: "mike", now: now))
    }

    func testOwnerScooterNameComesFromNewestOwnerNote() {
        let old = note("mike", connected: false, sinceAgo: 900, beatAgo: 900, owner: true, scooter: "Old name")
        let new = note("mike-ipad", connected: false, sinceAgo: 100, beatAgo: 100, owner: true, scooter: "Blue UT5")
        let family = note("emma", connected: true, sinceAgo: 50, beatAgo: 10, owner: false, scooter: "Ignored")
        XCTAssertEqual(Presence.ownerScooterName([old, new, family]), "Blue UT5")
        XCTAssertNil(Presence.ownerScooterName([family]))
    }

    func testCustomNameSurvivesDecodingAndDefaultsOff() throws {
        let legacy = #"{"peripheralID":"p","serial":"ABC","modelID":25382,"name":"UT5 MAX","shared":true}"#
        let s = try JSONDecoder().decode(SavedScooter.self, from: Data(legacy.utf8))
        XCTAssertFalse(s.customName)
        var renamed = s
        renamed.customName = true
        let back = try JSONDecoder().decode(SavedScooter.self, from: JSONEncoder().encode(renamed))
        XCTAssertTrue(back.customName)
    }
}
