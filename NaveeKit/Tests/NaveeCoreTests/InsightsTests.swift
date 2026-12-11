import XCTest
@testable import NaveeCore

final class InsightsTests: XCTestCase {
    private let day = 86_400.0
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let miles = InsightUnits(metric: false)
    private let km = InsightUnits(metric: true)

    /// A ride `daysAgo` days back: `distanceKm` at `whPerKm`, all of it at one speed and mode.
    private func ride(_ id: String, daysAgo: Double, distanceKm: Double = 8, whPerKm: Double? = 20, kmh: Int = 24,
                      mode: Int? = 2, climbM: Double? = 20, maxKmh: Double = 30, used: Int? = nil,
                      bins: [SpeedBin]? = nil) -> RideStats {
        let wh = whPerKm.map { $0 * distanceKm }
        let b = bins ?? [SpeedBin(kmh: kmh, mode: mode, km: distanceKm, whKm: wh == nil ? 0 : distanceKm, wh: wh ?? 0)]
        return RideStats(id: id, startedAt: now.addingTimeInterval(-daysAgo * day), scooterSerial: "S1", modelID: 23452,
                         distanceKm: distanceKm, movingS: distanceKm / Double(kmh) * 3600, maxKmh: maxKmh,
                         avgKmh: Double(kmh), climbM: climbM, netWh: wh, batteryUsedPct: used ?? Int(distanceKm), bins: b)
    }

    // MARK: Per-ride stats

    func testRideStatsBinsSpeedModeAndEnergy() {
        let dt = 2.0, kmh = 20.0, deg = 1 / 111_195.0
        let samples = (0..<200).map { i in
            RideSample(t: 1_000 + Double(i) * dt, lat: 42 + Double(i) * kmh / 3.6 * dt * deg, lon: -88, altM: 200, accM: 5,
                       gpsKmh: kmh, batteryPct: 80, voltage: 48, current: 10, seg: 0, mode: i < 100 ? 2 : 3)
        }
        let t = RideTrack(id: "r", scooterName: "ST3 Pro", modelID: 23452, startedAt: 1_000, samples: samples)
        let s = RideStats(RideAnalysis(t))
        XCTAssertEqual(s.bins.map(\.mode), [2, 3])
        XCTAssertTrue(s.bins.allSatisfy { $0.kmh == 19 || $0.kmh == 20 })
        XCTAssertEqual(s.bins.reduce(0) { $0 + $1.km }, s.distanceKm, accuracy: 0.01)
        // 480 W the whole way: 24 Wh/km.
        XCTAssertEqual(s.whPerKm ?? 0, 24, accuracy: 0.3)
        XCTAssertEqual(s.bins.reduce(0) { $0 + $1.wh } / s.bins.reduce(0) { $0 + $1.whKm }, 24, accuracy: 0.3)
    }

    func testOldSamplesWithoutModeStillDecode() throws {
        let json = #"{"t":1,"lat":42,"lon":-88,"seg":0}"#.data(using: .utf8)!
        XCTAssertNil(try JSONDecoder().decode(RideSample.self, from: json).mode)
    }

    // MARK: Battery health

    private func charges(_ ahs: [Double], spacingDays: Double) -> [ChargeSession] {
        ahs.enumerated().map { i, ah in
            SampleCharge.make(startedAt: now.timeIntervalSince1970 - Double(ahs.count - i) * spacingDays * day, ratedAh: ah)
        }
    }

    func testBatteryHealthNeedsThreeMeasurements() {
        XCTAssertNil(BatteryHealth.from(charges: charges([13.5, 13.5], spacingDays: 10), ratedWh: 600))
        let b = BatteryHealth.from(charges: charges([13.5, 13.5, 13.5], spacingDays: 10), ratedWh: 600)
        XCTAssertNotNil(b)
        XCTAssertNil(b?.fadePercent, "three charges over 20 days isn't enough to call it ageing")
        XCTAssertEqual(b?.reportedHealthPct, 97)
    }

    func testBatteryFadeAndRangeLost() {
        // Capacity drops about 10 % over eight charges, twenty days apart.
        let cs = charges([13.5, 13.4, 13.3, 13.1, 12.8, 12.5, 12.3, 12.15], spacingDays: 20)
        let b = BatteryHealth.from(charges: cs, ratedWh: 600)!
        XCTAssertEqual(b.fadePercent ?? 0, 8, accuracy: 3)
        XCTAssertNotNil(b.fadePerYearPercent)
        XCTAssertLessThan(b.currentWh, b.firstWh)

        let rides = (0..<5).map { ride("r\($0)", daysAgo: Double($0) + 1) }
        let rep = Intelligence.report(IntelligenceInput(rides: rides, charges: cs, modelID: 23452, units: miles, now: now))
        XCTAssertNotNil(rep.rangeLostKm)
        XCTAssertEqual(rep.rangeLostKm ?? 0, (b.firstWh - b.currentWh) / 20, accuracy: 0.5)
        XCTAssertTrue(rep.insights.contains { $0.kind == .rangeLost })
    }

    // MARK: Range

    func testPersonalRangeAndTripCheck() {
        let rides = [ride("a", daysAgo: 1, whPerKm: 20), ride("b", daysAgo: 2, whPerKm: 25), ride("c", daysAgo: 3, whPerKm: 15),
                     ride("old", daysAgo: 40, whPerKm: 60), ride("short", daysAgo: 0.5, distanceKm: 0.5, whPerKm: 90)]
        let r = PersonalRange.from(rides: rides, fullPackWh: 500, limit: 3)!
        XCTAssertEqual(r.ridesUsed, 3)
        XCTAssertEqual(r.whPerKm, 20, accuracy: 0.001, "the short ride and the oldest are left out")
        XCTAssertEqual(r.fullRangeKm, 25, accuracy: 0.001)

        let ok = TripCheck.check(distanceKm: 10, batteryPct: 80, range: r)
        XCTAssertTrue(ok.enough)
        XCTAssertEqual(ok.arrivalPct, 40, accuracy: 0.001)
        XCTAssertTrue(ok.sentence(miles).hasPrefix("Based on your last 3 rides, you have enough battery for this trip"))
        XCTAssertFalse(TripCheck.check(distanceKm: 20, batteryPct: 80, range: r).enough)
    }

    func testMonthTrendSaysLessRange() {
        // Last month 20 Wh/km, this month 22 Wh/km: about 9 % less range.
        let rides = (0..<4).map { ride("new\($0)", daysAgo: Double($0) * 5 + 1, whPerKm: 22) }
                  + (0..<4).map { ride("old\($0)", daysAgo: Double($0) * 5 + 35, whPerKm: 20) }
        let rep = Intelligence.report(IntelligenceInput(rides: rides, charges: [], modelID: 23452, units: miles, now: now))
        let i = rep.insights.first { $0.kind == .rangeTrend }
        XCTAssertEqual(i?.title, "Your scooter is getting 9% less range than it did last month")
        XCTAssertEqual(i?.tone, .warning)
    }

    func testMonthTrendStaysQuietOnSmallChanges() {
        let rides = (0..<4).map { ride("n\($0)", daysAgo: Double($0) + 1, whPerKm: 20.5) }
                  + (0..<4).map { ride("o\($0)", daysAgo: Double($0) + 35, whPerKm: 20) }
        XCTAssertNil(Intelligence.monthTrend(rides, now: now).flatMap { abs($0) >= 5 ? $0 : nil })
    }

    // MARK: Efficient speed

    func testSweetSpotInMiles() {
        // Cheapest around 27–29 km/h (16.8–18 mph), dearer below and above.
        let costs: [Int: Double] = [16: 26, 19: 22, 22: 19, 25: 16, 27: 14, 28: 14, 29: 15, 32: 20, 35: 26]
        let bins = costs.map { SpeedBin(kmh: $0.key, mode: 2, km: 3, whKm: 3, wh: 3 * $0.value) }
        let e = SpeedEfficiency.from(rides: [ride("x", daysAgo: 1, bins: bins)], units: miles)!
        XCTAssertEqual(e.unit, "mph")
        XCTAssertTrue((15...17).contains(e.bestLow), "best window starts at \(e.bestLow)")
        XCTAssertEqual(e.bestHigh - e.bestLow, 3)
        let rep = Intelligence.report(IntelligenceInput(rides: [ride("x", daysAgo: 1, bins: bins)], charges: [],
                                                        modelID: 23452, units: miles, now: now))
        XCTAssertTrue(rep.insights.contains { $0.title.hasPrefix("Your most efficient speed is between") && $0.title.hasSuffix("mph") })
    }

    func testSweetSpotNeedsEnoughRiding() {
        let bins = [SpeedBin(kmh: 20, mode: 2, km: 2, whKm: 2, wh: 40), SpeedBin(kmh: 24, mode: 2, km: 2, whKm: 2, wh: 40)]
        XCTAssertNil(SpeedEfficiency.from(rides: [ride("x", daysAgo: 1, bins: bins)], units: km))
    }

    // MARK: Eco

    func testEcoSavingsFromOwnEcoRiding() {
        // History: Eco at 24 km/h costs 18 Wh/km. Last ride: all Sport at 24 km/h, 24 Wh/km, 10 % of the battery.
        let history = (1...3).map { ride("eco\($0)", daysAgo: Double($0) + 1, whPerKm: 18, mode: 2) }
        let last = ride("sport", daysAgo: 0.2, distanceKm: 8, whPerKm: 24, mode: 3, used: 10)
        // Saved share: (24 - 18) / 24 of 10 % = 2.5 % → under the 3 % bar.
        XCTAssertNil(Intelligence.ecoSavings([last] + history))
        let thirsty = ride("sport", daysAgo: 0.2, distanceKm: 8, whPerKm: 30, mode: 3, used: 16)
        XCTAssertEqual(Intelligence.ecoSavings([thirsty] + history), 6)   // (30 − 18) / 30 × 16 = 6.4
    }

    func testNoEcoClaimWithoutEcoHistory() {
        let history = (1...3).map { ride("s\($0)", daysAgo: Double($0) + 1, whPerKm: 18, mode: 3) }
        let thirsty = ride("sport", daysAgo: 0.2, whPerKm: 30, mode: 3, used: 16)
        XCTAssertNil(Intelligence.ecoSavings([thirsty] + history))
        // Nor when the ride didn't record a mode at all.
        XCTAssertNil(Intelligence.ecoSavings([ride("x", daysAgo: 0.2, whPerKm: 30, mode: nil, used: 16)]
                                             + (1...3).map { ride("e\($0)", daysAgo: Double($0) + 1, whPerKm: 18, mode: 2) }))
    }

    // MARK: Charging

    func testChargeSlowerThanUsual() {
        // Three normal charges, then one at a lower current: a smaller rated Ah makes the % climb faster, so
        // instead build the slow one by stretching its timeline.
        var hist = charges([13.5, 13.5, 13.5], spacingDays: 3)
        var slow = SampleCharge.make(startedAt: now.timeIntervalSince1970 - 3_600)
        let t0 = slow.samples[0].t
        slow.samples = slow.samples.map { var s = $0; s.t = t0 + ($0.t - t0) * 1.4; return s }
        hist.append(slow)
        XCTAssertEqual(Intelligence.chargeSlower(history: hist, latest: nil), 29)   // 1 − 1/1.4
        XCTAssertNil(Intelligence.chargeSlower(history: Array(hist.prefix(3)) + [charges([13.5], spacingDays: 1)[0]], latest: nil))
    }

    // MARK: Maintenance

    func testMaintenanceApproachingAndDue() {
        let since = now.addingTimeInterval(-10 * day)
        let tire = MaintenanceReminder(serial: "S1", title: "Check tire wear", everyKm: 1000, everyDays: nil, sinceKm: 100, sinceDate: since)
        let brakes = MaintenanceReminder(serial: "S1", title: "Inspect brakes", everyKm: nil, everyDays: 14, sinceKm: nil, sinceDate: since)
        let lights = MaintenanceReminder(serial: "S1", title: "Clean lights", everyKm: nil, everyDays: 9, sinceKm: nil, sinceDate: since)
        let rep = Intelligence.report(IntelligenceInput(rides: [], charges: [], reminders: [tire, brakes, lights],
                                                        odometerKm: 1_040, modelID: 23452, units: miles, now: now))
        let m = rep.insights.filter { $0.kind == .maintenance }.map(\.title)
        XCTAssertTrue(m.contains("Coming up: Check tire wear"))
        XCTAssertTrue(m.contains("Coming up: Inspect brakes"))
        XCTAssertTrue(m.contains("Due now: Clean lights"))
        XCTAssertEqual(rep.insights.first?.title, "Due now: Clean lights", "due items come first")
    }

    // MARK: Achievements

    func testAchievementsAndStreak() {
        let rides = [ride("a", daysAgo: 0.1, distanceKm: 5, whPerKm: 18, climbM: 40, maxKmh: 31),
                     ride("b", daysAgo: 1.1, distanceKm: 12, whPerKm: 22, climbM: 15, maxKmh: 28),
                     ride("c", daysAgo: 2.1, distanceKm: 3, whPerKm: 25, climbM: 5, maxKmh: 25),
                     ride("d", daysAgo: 9, distanceKm: 4, whPerKm: 14, climbM: 0, maxKmh: 20)]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let a = Achievements.from(rides: rides, units: km, now: now, calendar: cal)
        func rec(_ k: Achievements.Record.Kind) -> Achievements.Record? { a.records.first { $0.kind == k } }
        XCTAssertEqual(rec(.longestRide)?.rideID, "b")
        XCTAssertEqual(rec(.biggestClimb)?.rideID, "a")
        XCTAssertEqual(rec(.mostEfficient)?.rideID, "d")
        XCTAssertEqual(rec(.topSpeed)?.rideID, "a")
        XCTAssertEqual(a.rideCount, 4)
        XCTAssertEqual(a.totalKm, 24, accuracy: 0.001)
        XCTAssertEqual(a.currentStreakDays, 3)
        XCTAssertEqual(a.longestStreakDays, 3)
        XCTAssertEqual(Set(a.newOnLatestRide), [.biggestClimb, .topSpeed])
    }

    func testStreakBreaks() {
        let rides = [ride("a", daysAgo: 3), ride("b", daysAgo: 4)]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let a = Achievements.from(rides: rides, units: km, now: now, calendar: cal)
        XCTAssertEqual(a.currentStreakDays, 0)
        XCTAssertEqual(a.longestStreakDays, 2)
    }

    // MARK: Learning

    func testEmptyDataExplainsWhatItNeeds() {
        let rep = Intelligence.report(IntelligenceInput(rides: [], charges: [], modelID: 23452, units: miles, now: now))
        XCTAssertTrue(rep.insights.isEmpty)
        XCTAssertEqual(rep.learning.count, 3)
        XCTAssertTrue(rep.learning.contains { $0.hasPrefix("Battery capacity: 0 of 3") })
        XCTAssertTrue(rep.learning.contains { $0.contains("0.6 mi") })
    }

    func testEcoModeNamePerModel() {
        XCTAssertEqual(Intelligence.ecoModeName(modelID: 23452), "Drive")
        XCTAssertEqual(Intelligence.ecoModeName(modelID: 25382), "Eco")
        XCTAssertEqual(Intelligence.ecoModeName(modelID: 0), "Eco")
    }

    func testTranslationHookFillsSlotsInTheTranslatedOrder() {
        let saved = IntelligenceText.localize
        defer { IntelligenceText.localize = saved }
        IntelligenceText.localize = { $0 == "Your most efficient speed is between {0} and {1} {2}" ? "{2}: {0}–{1} (test)" : $0 }
        let costs: [Int: Double] = [16: 26, 19: 22, 22: 19, 25: 16, 27: 14, 28: 14, 29: 15, 32: 20, 35: 26]
        let bins = costs.map { SpeedBin(kmh: $0.key, mode: 2, km: 3, whKm: 3, wh: 3 * $0.value) }
        let rep = Intelligence.report(IntelligenceInput(rides: [ride("x", daysAgo: 1, bins: bins)], charges: [],
                                                        modelID: 23452, units: miles, now: now))
        XCTAssertTrue(rep.insights.contains { $0.title.hasPrefix("mph: ") && $0.title.hasSuffix("(test)") })
    }
}
