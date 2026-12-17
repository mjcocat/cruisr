import XCTest
@testable import NaveeCore

final class RouteLegsTests: XCTestCase {
    // ~111 m per 0.001° of latitude.
    private func line(_ lat0: Double, _ lat1: Double) -> [GeoPoint] {
        stride(from: lat0, through: lat1, by: 0.001).map { GeoPoint(lat: $0, lon: -87.6) }
    }

    private func leg(_ lat0: Double, _ lat1: Double, arrive: String = "The destination is on your right") -> RouteLeg {
        let pts = line(lat0, lat1)
        let len = RoutePath(points: pts).lengthM
        return RouteLeg(points: pts,
                        steps: [NavStep(instruction: "Head north", atM: 0, kind: .depart),
                                NavStep(instruction: "Turn right onto Elm St", atM: len / 2, kind: .right),
                                NavStep(instruction: arrive, atM: len, kind: .arrive)],
                        segments: [RouteSegment(startM: 0, lengthM: len, climbM: 3, bearingDeg: 0)])
    }

    func testJoinTurnsInnerArrivalsIntoStopsAndOffsetsEverything() {
        let a = leg(41.880, 41.890), b = leg(41.890, 41.895)
        let lenA = RoutePath(points: a.points).lengthM, lenB = RoutePath(points: b.points).lengthM
        let j = RouteLegs.join([a, b], stopNames: ["Blue Bottle"])

        XCTAssertEqual(j.path.lengthM, lenA + lenB, accuracy: 1)
        XCTAssertEqual(j.steps.map(\.kind), [.depart, .right, .waypoint, .depart, .right, .arrive])
        XCTAssertEqual(j.steps[2].instruction, "Stop at Blue Bottle")
        XCTAssertEqual(j.steps[2].atM, lenA, accuracy: 0.5)
        XCTAssertEqual(j.steps[4].atM, lenA + lenB / 2, accuracy: 0.5)
        XCTAssertEqual(j.steps.last!.atM, lenA + lenB, accuracy: 0.5)
        XCTAssertEqual(j.stopAtM.count, 1)
        XCTAssertEqual(j.stopAtM[0], lenA, accuracy: 0.5)
        XCTAssertEqual(j.segments.map(\.startM)[1], lenA, accuracy: 0.5)
        XCTAssertEqual(RouteProfile.totalClimbM(j.segments), 6, accuracy: 0.01)
    }

    func testGapBetweenLegsIsCounted() {
        // Leg two starts ~22 m past where leg one ends (Apple snapped the stop to a different road).
        let a = leg(41.880, 41.890), b = leg(41.8902, 41.895)
        let j = RouteLegs.join([a, b], stopNames: ["X"])
        let gap = Geo.distanceM(a.points.last!, b.points.first!)
        XCTAssertEqual(j.steps.last!.atM, j.path.lengthM, accuracy: 0.5)
        XCTAssertEqual(j.steps[3].atM, RoutePath(points: a.points).lengthM + gap, accuracy: 0.5)
    }

    func testSingleLegIsUnchanged() {
        let a = leg(41.880, 41.890)
        let j = RouteLegs.join([a], stopNames: [])
        XCTAssertEqual(j.steps, a.steps)
        XCTAssertTrue(j.stopAtM.isEmpty)
    }

    func testGuidanceAnnouncesTheStopAndCarriesOn() {
        let j = RouteLegs.join([leg(41.880, 41.890), leg(41.890, 41.900)], stopNames: ["the bakery"])
        var t = GuidanceTracker(steps: j.steps, routeLengthM: j.path.lengthM, metric: false)
        _ = t.departurePrompt()
        var said: [String] = []
        var arrivedEarly = false
        let stopAt = j.stopAtM[0]
        for d in stride(from: 0.0, through: j.path.lengthM, by: 10) {
            let u = t.update(match: RouteMatch(alongM: d, offsetM: 2), accuracyM: 5, speedKmh: 20)
            if let s = u.speak { said.append(s) }
            if u.arrived, d < j.path.lengthM - 30 { arrivedEarly = true }
        }
        XCTAssertFalse(arrivedEarly, "a stop must not end the ride")
        XCTAssertTrue(said.contains { $0.lowercased().contains("stop at the bakery") }, "\(said)")
        XCTAssertEqual(said.last, "You have arrived.")
        XCTAssertGreaterThan(stopAt, 0)
    }

    func testBestInsertIndexPicksTheSmallestDetour() {
        let o = GeoPoint(lat: 41.80, lon: -87.6), d = GeoPoint(lat: 41.90, lon: -87.6)
        let s1 = GeoPoint(lat: 41.85, lon: -87.6)
        // Between origin and the existing stop.
        XCTAssertEqual(RouteLegs.bestInsertIndex(origin: o, stops: [s1], destination: d, new: GeoPoint(lat: 41.82, lon: -87.6)), 0)
        // Between the stop and the destination.
        XCTAssertEqual(RouteLegs.bestInsertIndex(origin: o, stops: [s1], destination: d, new: GeoPoint(lat: 41.88, lon: -87.6)), 1)
        // No stops yet: it goes first.
        XCTAssertEqual(RouteLegs.bestInsertIndex(origin: o, stops: [], destination: d, new: s1), 0)
    }
}
