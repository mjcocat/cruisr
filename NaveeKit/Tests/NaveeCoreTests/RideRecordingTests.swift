import XCTest
@testable import NaveeCore

final class RideRecordingTests: XCTestCase {
    /// A straight ride north at a steady speed: `n` samples every `dt` seconds.
    private func straight(n: Int, kmh: Double, dt: Double = 2, seg: Int = 0, t0: Double = 1_000,
                          lat0: Double = 42.0, power: (Double, Double)? = (48, 10)) -> [RideSample] {
        let metresPerStep = kmh / 3.6 * dt
        let degPerMetre = 1 / 111_195.0
        return (0..<n).map { i in
            RideSample(t: t0 + Double(i) * dt, lat: lat0 + Double(i) * metresPerStep * degPerMetre, lon: -88.0,
                       altM: 200, accM: 5, gpsKmh: kmh, batteryPct: 80 - i / 50,
                       voltage: power?.0, current: power?.1, seg: seg)
        }
    }

    private func track(_ s: [RideSample]) -> RideTrack {
        RideTrack(id: "t", scooterName: "ST3 Pro", modelID: 23452, startedAt: s.first?.t ?? 0, samples: s)
    }

    func testSteadyRideTotals() {
        // 300 samples x 2 s at 20 km/h = 598 s of riding ≈ 3.32 km.
        let a = RideAnalysis(track(straight(n: 300, kmh: 20)))
        XCTAssertEqual(a.distanceKm, 20 * 598 / 3600, accuracy: 0.01)
        XCTAssertEqual(a.movingS, 598, accuracy: 0.1)
        XCTAssertEqual(a.avgMovingKmh, 20, accuracy: 0.1)
        XCTAssertEqual(a.maxKmh, 20, accuracy: 0.01)
        // 48 V x 10 A = 480 W for 598 s ≈ 79.7 Wh, ≈ 24 Wh/km.
        XCTAssertEqual(a.energyWh ?? 0, 480 * 598 / 3600, accuracy: 0.1)
        XCTAssertEqual(a.whPerKm ?? 0, 24, accuracy: 0.2)
        XCTAssertEqual(a.avgPowerW ?? 0, 480, accuracy: 0.1)
        XCTAssertEqual(a.batteryUsedPct, 5)
        XCTAssertTrue(a.stops.isEmpty)
    }

    func testPauseGapIsNeitherDistanceNorMovingTime() {
        let first = straight(n: 100, kmh: 20)
        // Resume 10 minutes later, 5 km further north (as if the rider walked or drove).
        let second = straight(n: 100, kmh: 20, seg: 1, t0: first.last!.t + 600, lat0: first.last!.lat + 0.045)
        var t = track(first + second)
        t.pausedSeconds = 600
        let a = RideAnalysis(t)
        XCTAssertEqual(a.distanceKm, 2 * 20 * 198 / 3600, accuracy: 0.01)
        XCTAssertEqual(a.movingS, 2 * 198, accuracy: 0.1)
        XCTAssertEqual(a.elapsedS, 2 * 198, accuracy: 0.1)
    }

    func testStopsAreFoundBetweenMovingStretches() {
        let a1 = straight(n: 50, kmh: 20)
        let last = a1.last!
        // 40 s standing still at the same spot.
        let stopped = (1...20).map { i in
            RideSample(t: last.t + Double(i) * 2, lat: last.lat, lon: last.lon, altM: 200, accM: 5, gpsKmh: 0)
        }
        let a2 = straight(n: 50, kmh: 20, t0: stopped.last!.t + 2, lat0: last.lat)
        let a = RideAnalysis(track(a1 + stopped + a2))
        XCTAssertEqual(a.stops.count, 1)
        XCTAssertEqual(a.stops.first?.durationS ?? 0, 38, accuracy: 4)
        XCTAssertLessThan(a.movingS, a.elapsedS - 30)
    }

    func testSingleSpikeDoesNotSetTopSpeed() {
        var s = straight(n: 60, kmh: 20)
        s[30].gpsKmh = 75
        let a = RideAnalysis(track(s))
        XCTAssertLessThan(a.maxKmh, 25)
    }

    func testElevationDeadbandIgnoresNoise() {
        var s = straight(n: 200, kmh: 20)
        for i in s.indices { s[i].altM = 200 + (i % 2 == 0 ? 1.5 : -1.5) }   // ±1.5 m jitter
        XCTAssertEqual(RideAnalysis(track(s)).elevationGainM ?? -1, 0, accuracy: 0.01)
        for i in s.indices { s[i].altM = 200 + Double(i) * 0.25 }           // a steady 50 m climb
        let a = RideAnalysis(track(s))
        XCTAssertEqual(a.elevationGainM ?? 0, 49.75, accuracy: 4)
        XCTAssertEqual(a.elevationLossM ?? -1, 0, accuracy: 0.01)
    }

    func testSplitsAndSpeedBands() {
        // 3.32 km at 20 km/h: three full km splits plus a 0.32 km partial.
        let a = RideAnalysis(track(straight(n: 300, kmh: 20)))
        let splits = a.splits(everyKm: 1)
        XCTAssertEqual(splits.count, 4)
        XCTAssertEqual(splits[0].distanceKm, 1, accuracy: 0.02)
        XCTAssertEqual(splits[0].avgKmh, 20, accuracy: 0.5)
        XCTAssertEqual(splits.map(\.distanceKm).reduce(0, +), a.distanceKm, accuracy: 0.001)
        XCTAssertEqual(a.splits(everyKm: 1.609344).count, 2)   // 2 full miles; the 0.06 mi left is too short to list
        let bands = a.timeInSpeedBands(edgesKmh: [10, 15, 25])
        XCTAssertEqual(bands[2], 598, accuracy: 0.1)                  // all of it in 15–25
        XCTAssertEqual(bands[0] + bands[1] + bands[3], 0, accuracy: 0.01)
    }

    func testColorScale() {
        var s = straight(n: 100, kmh: 10) + straight(n: 100, kmh: 30, t0: 1_200, lat0: 42.006)
        s = s.enumerated().map { var x = $0.element; x.seg = 0; return x }
        let a = RideAnalysis(track(s))
        XCTAssertEqual(a.scaleLowKmh, 10, accuracy: 1)
        XCTAssertEqual(a.scaleHighKmh, 30, accuracy: 1)
        XCTAssertEqual(a.colorFraction(10), 0, accuracy: 0.05)
        XCTAssertEqual(a.colorFraction(30), 1, accuracy: 0.05)
        XCTAssertEqual(a.colorFraction(99), 1)
        XCTAssertEqual(a.colorFractions.count, s.count)
    }

    func testFilterDropsBadFixesAndJitter() {
        let f = RideSampleFilter()
        let a = RideSample(t: 0, lat: 42, lon: -88, accM: 5)
        XCTAssertTrue(f.keep(a, after: nil))
        XCTAssertFalse(f.keep(RideSample(t: 1, lat: 42.0001, lon: -88, accM: 60), after: a))   // poor accuracy
        XCTAssertFalse(f.keep(RideSample(t: 1, lat: 42.00001, lon: -88, accM: 5), after: a))   // 1 m, 1 s
        XCTAssertTrue(f.keep(RideSample(t: 11, lat: 42.00001, lon: -88, accM: 5), after: a))   // 1 m but 11 s
        XCTAssertTrue(f.keep(RideSample(t: 2, lat: 42.0001, lon: -88, accM: 5), after: a))     // 11 m in 2 s
        XCTAssertFalse(f.keep(RideSample(t: 2, lat: 42.01, lon: -88, accM: 5), after: a))      // 1.1 km in 2 s
    }

    func testAutoStartAndStop() {
        var d = AutoRideDetector()
        XCTAssertEqual(d.update(speedKmh: 10, at: 0), .none)
        XCTAssertEqual(d.update(speedKmh: 10, at: 5), .none)
        XCTAssertEqual(d.update(speedKmh: 10, at: 9), .start)
        XCTAssertEqual(d.update(speedKmh: 0, at: 20), .none)
        XCTAssertEqual(d.update(speedKmh: 0, at: 200), .none)
        XCTAssertEqual(d.update(speedKmh: 12, at: 210), .none)    // moving again resets the stop clock
        XCTAssertEqual(d.update(speedKmh: 0, at: 220), .none)
        XCTAssertEqual(d.update(speedKmh: 0, at: 519), .none)
        XCTAssertEqual(d.update(speedKmh: 0, at: 521), .stop)
        // A brief walk-speed blip doesn't start a ride.
        XCTAssertEqual(d.update(speedKmh: 7, at: 530), .none)
        XCTAssertEqual(d.update(speedKmh: 3, at: 535), .none)
        XCTAssertEqual(d.update(speedKmh: 7, at: 540), .none)
    }

    func testGPXAndCodable() throws {
        var s = straight(n: 3, kmh: 18)
        s[2].seg = 1
        var t = track(s)
        t.name = "Pizza & back"
        let a = RideAnalysis(t)
        let gpx = a.gpx(title: t.name!)
        XCTAssertTrue(gpx.contains("<name>Pizza &amp; back</name>"))
        XCTAssertEqual(gpx.components(separatedBy: "<trkseg>").count - 1, 2)
        XCTAssertEqual(gpx.components(separatedBy: "<trkpt ").count - 1, 3)
        XCTAssertTrue(gpx.contains("<time>1970-01-01T00:16:40Z</time>"))
        XCTAssertEqual(RideAnalysis.iso8601(1_796_252_609), "2026-12-02T23:03:29Z")
        XCTAssertEqual(RideAnalysis.fixed(-88.123456789, 7), "-88.1234568")
        let data = try JSONEncoder().encode(t)
        XCTAssertEqual(try JSONDecoder().decode(RideTrack.self, from: data), t)
    }

    func testSampleRideLooksLikeARide() {
        let a = RideAnalysis(SampleRide.make(startedAt: 1_796_000_000))
        XCTAssertGreaterThan(a.distanceKm, 4)
        XCTAssertEqual(a.stops.count, 2)
        XCTAssertGreaterThan(a.maxKmh, 30)
        XCTAssertGreaterThan(a.elevationGainM ?? 0, 10)
        XCTAssertGreaterThan(a.regenWh ?? 0, 0)
        XCTAssertGreaterThan(a.batteryUsedPct ?? 0, 0)
        XCTAssertLessThanOrEqual(a.series().count, 241)
        XCTAssertEqual(a.series().last?.distanceKm ?? 0, a.distanceKm, accuracy: 0.0001)
    }

    func testTitles() {
        var t = track([])
        XCTAssertEqual(t.title(hourOfDay: 8), "Morning ride")
        XCTAssertEqual(t.title(hourOfDay: 18), "Evening ride")
        XCTAssertEqual(t.title(hourOfDay: 23), "Night ride")
        t.name = "Commute"
        XCTAssertEqual(t.title(hourOfDay: 8), "Commute")
    }
}
