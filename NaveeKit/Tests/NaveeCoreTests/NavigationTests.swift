import XCTest
@testable import NaveeCore

final class EnergyModelTests: XCTestCase {
    /// ERideHero's ST3 Pro range tests (596.7 Wh, ~80 kg tester): 19.2 mi @ 19.8 mph avg ("speed priority"),
    /// 24.9 mi @ 15.2 mph ("regular"), 29.7 mi @ 12.1 mph ("range priority"). The uncalibrated physics
    /// model (learned factor 1.0) should land within ~12% of each without any per-speed tuning.
    func testReproducesIndependentST3ProRangeTests() {
        let model = EnergyModel(profile: .defaults(forModel: 23452, riderKg: 80))
        let usable = model.fullPackUsableWh(PackState(percent: 100))
        for (mph, miles) in [(19.8, 19.2), (15.2, 24.9), (12.1, 29.7)] {
            let kmh = mph * 1.609344
            let predictedMi = usable / model.flatWhPerKm(speedKmh: kmh) / 1.609344
            XCTAssertEqual(predictedMi, miles, accuracy: miles * 0.12, "at \(mph) mph")
        }
    }

    func testFasterHeavierUphillAndHeadwindAllCostMore() {
        let m = EnergyModel(profile: .defaults(forModel: 25382))
        let base = m.predictedWh(lengthM: 1000, climbM: 0, speedKmh: 20, bearingDeg: 0, weather: .calm)
        XCTAssertGreaterThan(m.predictedWh(lengthM: 1000, climbM: 0, speedKmh: 30, bearingDeg: 0, weather: .calm), base)
        XCTAssertGreaterThan(m.predictedWh(lengthM: 1000, climbM: 30, speedKmh: 20, bearingDeg: 0, weather: .calm), base)
        // Wind FROM the north while riding north = headwind; riding south = tailwind.
        let wind = RideWeather(airTempC: 15, windSpeedMs: 5, windFromDeg: 0)
        let head = m.predictedWh(lengthM: 1000, climbM: 0, speedKmh: 20, bearingDeg: 0, weather: wind)
        let tail = m.predictedWh(lengthM: 1000, climbM: 0, speedKmh: 20, bearingDeg: 180, weather: wind)
        XCTAssertGreaterThan(head, base * 1.3)
        XCTAssertLessThan(tail, base)
        var heavy = m; heavy.profile.riderKg += 40
        XCTAssertGreaterThan(heavy.predictedWh(lengthM: 1000, climbM: 0, speedKmh: 20, bearingDeg: 0, weather: .calm), base)
    }

    func testSteepDescentRegensButLessThanClimbCost() {
        let m = EnergyModel(profile: .defaults(forModel: 25382))
        let up = m.predictedWh(lengthM: 500, climbM: 40, speedKmh: 20, bearingDeg: nil, weather: .calm)
        let down = m.predictedWh(lengthM: 500, climbM: -40, speedKmh: 20, bearingDeg: nil, weather: .calm)
        XCTAssertLessThan(down, 0)               // net regen on a steep descent
        XCTAssertLessThan(abs(down), up)        // never get back what the climb cost
    }

    func testColdPackHasLessUsableEnergy() {
        let m = EnergyModel(profile: .defaults(forModel: 25382))
        let warm = m.fullPackUsableWh(PackState(percent: 100, temperatureC: 25))
        let cold = m.fullPackUsableWh(PackState(percent: 100, temperatureC: 0))
        XCTAssertEqual(warm, 716 * 0.92, accuracy: 0.5)
        XCTAssertEqual(cold / warm, 0.84, accuracy: 0.001)
        XCTAssertEqual(EnergyModel.temperatureFactor(-40), 0.65)
    }

    func testRatedCapacityFromScooterOverridesSpecSheet() {
        let p = VehicleProfile.defaults(forModel: 23452).adjusted(ratedCapacityAh: 12.0)
        XCTAssertEqual(p.nominalPackWh, 12.0 * 46.8, accuracy: 0.01)
        XCTAssertEqual(VehicleProfile.defaults(forModel: 23452).adjusted(ratedCapacityAh: 0).nominalPackWh, 596.7)
    }
}

final class RoutePathTests: XCTestCase {
    // A 2 km straight line due east along the equator-ish latitude of Chicago, plus a dogleg north.
    let a = GeoPoint(lat: 41.88, lon: -87.65)
    lazy var b = GeoPoint(lat: 41.88, lon: -87.65 + 2000 / (111_320 * cos(41.88 * .pi / 180)))
    lazy var c = GeoPoint(lat: 41.88 + 1000 / 111_132, lon: b.lon)

    func testLengthAndInterpolation() {
        let path = RoutePath(points: [a, b, c])
        XCTAssertEqual(path.lengthM, 3000, accuracy: 15)
        let mid = path.point(atDistance: 1000)!
        XCTAssertEqual(Geo.distanceM(a, mid), 1000, accuracy: 10)
        XCTAssertEqual(path.bearing(atDistance: 500)!, 90, accuracy: 1)
        XCTAssertEqual(path.bearing(atDistance: 2500)!, 0, accuracy: 1)
    }

    func testMatchSnapsAndMeasuresOffset() {
        let path = RoutePath(points: [a, b, c])
        // 20 m north of the 1 km mark.
        let p = GeoPoint(lat: a.lat + 20 / 111_132, lon: path.point(atDistance: 1000)!.lon)
        let m = path.match(p)!
        XCTAssertEqual(m.alongM, 1000, accuracy: 10)
        XCTAssertEqual(m.offsetM, 20, accuracy: 1)
    }

    func testMatchWindowPreventsJumpingOnOutAndBackRoutes() {
        // Out to b and back to a: a point near the start matches the start, not the return leg, given a hint.
        let path = RoutePath(points: [a, b, a])
        let nearStart = GeoPoint(lat: a.lat, lon: a.lon + 0.0005)
        XCTAssertLessThan(path.match(nearStart, hintM: 0)!.alongM, 100)
        XCTAssertGreaterThan(path.match(nearStart, hintM: 3900)!.alongM, 3800)
    }

    func testSegmentsSmoothElevationNoise() {
        let path = RoutePath(points: [a, b])
        let d = path.sampleDistances(spacingM: 100)
        XCTAssertEqual(d.count, 21)
        // Flat road with ±2 m DEM noise: raw would count ~40 m of "climb"; smoothed should be far less.
        let noisy = d.indices.map { $0 % 2 == 0 ? 180.0 : 182.0 }
        let segs = RouteProfile.segments(path: path, sampleDistances: d, elevationsM: noisy)
        XCTAssertEqual(segs.count, 20)
        XCTAssertLessThan(RouteProfile.totalClimbM(segs), 8)
        // A real 30 m hill survives smoothing.
        let hill = d.map { 180 + 30 * $0 / path.lengthM }
        XCTAssertEqual(RouteProfile.totalClimbM(RouteProfile.segments(path: path, sampleDistances: d, elevationsM: hill)), 30, accuracy: 0.5)
    }

    func testReversedRouteFlipsClimbAndBearing() {
        let segs = [RouteSegment(startM: 0, lengthM: 100, climbM: 5, bearingDeg: 90),
                    RouteSegment(startM: 100, lengthM: 200, climbM: -2, bearingDeg: 0)]
        let r = RouteProfile.reversed(segs)
        XCTAssertEqual(r.map(\.startM), [0, 200])
        XCTAssertEqual(r.map(\.climbM), [2, -5])
        XCTAssertEqual(r.map { $0.bearingDeg! }, [180, 270])
    }
}

final class RangePlannerTests: XCTestCase {
    let flat10km = (0..<10).map { RouteSegment(startM: Double($0) * 1000, lengthM: 1000, climbM: 0, bearingDeg: 0) }

    func planner(_ id: Int = 25382) -> RangePlanner { RangePlanner(model: EnergyModel(profile: .defaults(forModel: id))) }

    func testComfortableTrip() {
        let f = planner().forecast(segments: flat10km, pack: PackState(percent: 80), cruiseKmh: 25)
        XCTAssertEqual(f.verdict, .comfortable)
        XCTAssertEqual(f.remainingM, 10_000)
        // UT5 Max, 80 kg rider, 25 km/h: ~15 Wh/km → 10 km costs a bit over 20% of the pack.
        XCTAssertGreaterThan(f.arrivalPercent, 50)
        XCTAssertLessThan(f.arrivalPercent, 70)
        XCTAssertGreaterThan(f.rangeToEmptyM, 30_000)  // well past the destination
        XCTAssertNil(f.reserveHitM)
    }

    func testRangeToEmptyMatchesArrivalArithmetic() {
        let p = planner()
        let f = p.forecast(segments: flat10km, pack: PackState(percent: 50), cruiseKmh: 25)
        let full = p.model.fullPackUsableWh(PackState(percent: 50))
        let whPerM = f.neededWh / f.remainingM
        XCTAssertEqual(f.rangeToEmptyM, 0.5 * full / whPerM, accuracy: 50)
    }

    func testProgressCountsOnlyWhatsLeft() {
        let p = planner()
        let whole = p.forecast(segments: flat10km, pack: PackState(percent: 50), cruiseKmh: 25)
        let half = p.forecast(segments: flat10km, progressM: 5_500, pack: PackState(percent: 50), cruiseKmh: 25)
        XCTAssertEqual(half.remainingM, 4_500, accuracy: 0.01)
        XCTAssertEqual(half.neededWh, whole.neededWh * 0.45, accuracy: 0.01)
    }

    func testLowBatteryAdvisesSlowerSpeedThenGivesUp() {
        let p = planner()
        // Find a charge where 30 km/h fails but slower works.
        let at30 = p.forecast(segments: flat10km, pack: PackState(percent: 100), cruiseKmh: 30).neededWh
        let full = p.model.fullPackUsableWh(PackState(percent: 100))
        let pct = (at30 * 0.85) / full * 100 + p.reservePercent   // enough for 85% of the 30 km/h energy
        let f = p.forecast(segments: flat10km, pack: PackState(percent: pct), cruiseKmh: 30)
        guard case .slowDown(let v) = f.verdict else { return XCTFail("expected slowDown, got \(f.verdict)") }
        XCTAssertLessThan(v, 30); XCTAssertGreaterThanOrEqual(v, p.minAdviseKmh)
        // …and riding at exactly the advice actually arrives above the reserve.
        let check = p.forecast(segments: flat10km, pack: PackState(percent: pct), cruiseKmh: v)
        XCTAssertGreaterThanOrEqual(check.arrivalPercent, p.reservePercent)

        let dead = p.forecast(segments: flat10km, pack: PackState(percent: 6), cruiseKmh: 25)
        guard case .cannotReach(let short) = dead.verdict else { return XCTFail("expected cannotReach, got \(dead.verdict)") }
        XCTAssertGreaterThan(short, 5_000)
        XCTAssertNotNil(dead.reserveHitM)
        XCTAssertLessThan(dead.rangeToEmptyM, 10_000)
    }

    func testHillsMatterOneWay() {
        let p = planner()
        let up = (0..<10).map { RouteSegment(startM: Double($0) * 1000, lengthM: 1000, climbM: 15, bearingDeg: 0) }
        let out = p.forecast(segments: up, pack: PackState(percent: 60), cruiseKmh: 25)
        let back = p.forecast(segments: RouteProfile.reversed(up), pack: PackState(percent: 60), cruiseKmh: 25)
        let flat = p.forecast(segments: flat10km, pack: PackState(percent: 60), cruiseKmh: 25)
        XCTAssertGreaterThan(flat.arrivalPercent - out.arrivalPercent, 2)
        XCTAssertGreaterThan(back.arrivalPercent, flat.arrivalPercent)
    }

    func testModelledWhForAStretch() {
        let p = planner()
        let wh = p.modelledWh(segments: flat10km, fromM: 500, toM: 2500, speedKmh: 20)
        XCTAssertEqual(wh, 2 * p.model.physicsWh(lengthM: 1000, climbM: 0, speedKmh: 20, bearingDeg: 0, weather: .calm), accuracy: 0.001)
    }
}

final class TripEnergyMeterTests: XCTestCase {
    func testPowerIntegrationAndGapCap() {
        var m = TripEnergyMeter(startPercent: 80, fullUsableWh: 600)
        m.addPower(watts: 360, atMs: 0)
        m.addPower(watts: 360, atMs: 10_000)      // 10 s gap capped to 5 s → 0.5 Wh
        m.addPower(watts: 360, atMs: 11_000)      // +0.1 Wh
        XCTAssertEqual(m.powerWh, 0.6, accuracy: 1e-9)
    }

    func testSocGuardsAgainstUnderReadingCurrentSensor() {
        var m = TripEnergyMeter(startPercent: 80, fullUsableWh: 600)
        m.addPower(watts: 100, atMs: 0); m.addPower(watts: 100, atMs: 3_600)   // 0.1 Wh by power
        // Pack dropped 80 → 75: at least 4% (one step of quantisation forgiven) = 24 Wh.
        XCTAssertEqual(m.actualWh(currentPercent: 75), 24, accuracy: 1e-9)
    }

    func testBlendingMovesFromPriorToEvidence() {
        var m = TripEnergyMeter(startPercent: 80, fullUsableWh: 600)
        XCTAssertEqual(m.blendedFactor(prior: 1.1, currentPercent: 80), 1.1, accuracy: 1e-9)  // no evidence yet
        // Ridden 100 Wh-worth by the model, but the pack says 150 Wh (+1% quantisation slack).
        m.addModelled(100)
        let pct: Double = 80 - (150.0 / 600 * 100) - 1
        let k = m.blendedFactor(prior: 1.0, currentPercent: pct)
        XCTAssertEqual(k, (1.0 * 25 + 150) / 125, accuracy: 1e-9)
        XCTAssertEqual(m.updatedLearnedFactor(prior: 1.0, endPercent: pct), 0.8 + 0.2 * 1.5, accuracy: 1e-9)
        XCTAssertEqual(TripEnergyMeter(startPercent: 50, fullUsableWh: 600).updatedLearnedFactor(prior: 1.2, endPercent: 49), 1.2)
    }
}

final class RangeAlertMonitorTests: XCTestCase {
    func forecast(_ v: RangeVerdict, _ arrive: Double = 10) -> RangeForecast {
        RangeForecast(remainingM: 5000, neededWh: 100, arrivalPercent: arrive, rangeToEmptyM: 6000, reserveHitM: nil,
                      verdict: v, consumptionFactor: 1)
    }

    func testEscalationNeedsToHold() {
        var mon = RangeAlertMonitor()
        XCTAssertNil(mon.initial(forecast(.comfortable, 40), nowS: 0))
        XCTAssertNil(mon.update(forecast(.slowDown(maxKmh: 20), -2), nowS: 1))
        XCTAssertNil(mon.update(forecast(.comfortable, 30), nowS: 3))           // blip clears
        XCTAssertNil(mon.update(forecast(.slowDown(maxKmh: 20), -2), nowS: 4))
        XCTAssertNil(mon.update(forecast(.slowDown(maxKmh: 20), -2), nowS: 10))
        XCTAssertEqual(mon.update(forecast(.slowDown(maxKmh: 20), -2), nowS: 14), .slowDown(maxKmh: 20, arrivalPercent: -2))
        XCTAssertNil(mon.update(forecast(.slowDown(maxKmh: 20), -2), nowS: 20))  // no repeat yet
    }

    func testRepeatAndSpeedDropAndRecovery() {
        var mon = RangeAlertMonitor()
        XCTAssertEqual(mon.initial(forecast(.slowDown(maxKmh: 22), 1), nowS: 0), .slowDown(maxKmh: 22, arrivalPercent: 1))
        XCTAssertNil(mon.update(forecast(.slowDown(maxKmh: 21), 0), nowS: 20))          // small change: quiet
        XCTAssertEqual(mon.update(forecast(.slowDown(maxKmh: 18), -1), nowS: 30), .slowDown(maxKmh: 18, arrivalPercent: -1))
        XCTAssertEqual(mon.update(forecast(.slowDown(maxKmh: 18), -1), nowS: 211), .slowDown(maxKmh: 18, arrivalPercent: -1))
        XCTAssertEqual(mon.update(forecast(.cannotReach(shortM: 900), -6), nowS: 215), nil)
        XCTAssertEqual(mon.update(forecast(.cannotReach(shortM: 900), -6), nowS: 226), .cannotReach(shortM: 900))
        XCTAssertNil(mon.update(forecast(.tight, 7), nowS: 230))
        XCTAssertEqual(mon.update(forecast(.tight, 7), nowS: 261), .recovered(arrivalPercent: 7))
        XCTAssertNil(mon.update(forecast(.comfortable, 20), nowS: 300))
        XCTAssertNil(mon.update(forecast(.comfortable, 20), nowS: 400))   // tight→comfortable isn't news
    }
}

final class GuidanceTests: XCTestCase {
    func testClassifyInstructions() {
        XCTAssertEqual(ManeuverKind.classify("Turn left onto W Madison St"), .left)
        XCTAssertEqual(ManeuverKind.classify("Turn right"), .right)
        XCTAssertEqual(ManeuverKind.classify("Slight right onto the bike path"), .slightRight)
        XCTAssertEqual(ManeuverKind.classify("Make a U-turn"), .uTurn)
        XCTAssertEqual(ManeuverKind.classify("Keep left at the fork"), .keepLeft)
        XCTAssertEqual(ManeuverKind.classify("Take the 2nd exit at the roundabout"), .roundabout)
        XCTAssertEqual(ManeuverKind.classify("The destination is on your right"), .arrive)
        XCTAssertEqual(ManeuverKind.classify("Continue onto Lake Shore Dr"), .straight)
    }

    func testDistancesReadLikeANavApp() {
        XCTAssertEqual(NavDistance.short(243, metric: false), "800 ft")
        XCTAssertEqual(NavDistance.short(50, metric: false), "175 ft")
        XCTAssertEqual(NavDistance.short(1609.344 * 2.34, metric: false), "2.3 mi")
        XCTAssertEqual(NavDistance.short(430, metric: true), "450 m")
        XCTAssertEqual(NavDistance.short(1250, metric: true), "1.3 km")
        XCTAssertEqual(NavDistance.spoken(400, metric: false), "In a quarter mile")
        XCTAssertEqual(NavDistance.spoken(120, metric: false), "In 400 feet")
        XCTAssertEqual(NavDistance.spoken(1609.344, metric: false), "In 1.0 mile")
        XCTAssertEqual(NavDistance.spoken(300, metric: true), "In 300 meters")
    }

    func testStepsFromAppleRouteSteps() {
        let steps = NavStep.fromRouteSteps([("", 0), ("Turn right onto Main St", 400), ("Turn left onto 2nd Ave", 600),
                                            ("The destination is on your left", 250)])
        XCTAssertEqual(steps.map(\.atM), [0, 400, 1000])
        XCTAssertEqual(steps.map(\.kind), [.right, .left, .arrive])
    }

    func testPromptsOffRouteAndArrival() {
        let steps = [NavStep(instruction: "Head east on Lake St", atM: 0, kind: .depart),
                     NavStep(instruction: "Turn left onto Oak Ave", atM: 1000, kind: .left),
                     NavStep(instruction: "Arrive", atM: 1500, kind: .arrive)]
        var g = GuidanceTracker(steps: steps, routeLengthM: 1500, metric: false)
        g.minGapM = 0
        XCTAssertEqual(g.departurePrompt(), "Head east on Lake St, then in half a mile, turn left onto Oak Ave.")
        func at(_ d: Double, off: Double = 2, acc: Double = 5) -> GuidanceUpdate {
            g.update(match: RouteMatch(alongM: d, offsetM: off), accuracyM: acc, speedKmh: 25)
        }
        XCTAssertNil(at(100).speak)
        let early = at(800)                 // departure already named this turn → no repeat heads-up
        XCTAssertNil(early.speak)
        XCTAssertEqual(early.nextStepIndex, 1)
        XCTAssertEqual(at(950).speak, "Turn left onto Oak Ave")
        XCTAssertEqual(at(1010).nextStepIndex, 2)
        // Off-route: needs 3 consecutive confident fixes; a fuzzy fix doesn't count.
        XCTAssertFalse(at(1100, off: 60).offRoute)
        XCTAssertFalse(at(1100, off: 60, acc: 80).offRoute)
        XCTAssertFalse(at(1100, off: 60).offRoute)
        XCTAssertTrue(at(1100, off: 60).offRoute)
        XCTAssertFalse(at(1110, off: 5).offRoute)
        let end = at(1490)
        XCTAssertTrue(end.arrived)
        XCTAssertEqual(end.speak, "You have arrived.")
    }
}

final class SpokenTextTests: XCTestCase {
    func testExpandsStreetAbbreviations() {
        XCTAssertEqual(SpokenText.expand("Continue onto N Michigan Ave"), "Continue onto North Michigan Avenue")
        XCTAssertEqual(SpokenText.expand("Turn right onto St Charles Rd"), "Turn right onto Saint Charles Road")
        XCTAssertEqual(SpokenText.expand("Turn left onto Main St"), "Turn left onto Main Street")
        XCTAssertEqual(SpokenText.expand("Keep right onto Lake Shore Dr N"), "Keep right onto Lake Shore Drive North")
        XCTAssertEqual(SpokenText.expand("Turn left onto W. Madison St."), "Turn left onto West Madison Street")
        XCTAssertEqual(SpokenText.expand("In 700 feet, turn left onto E Wacker Dr."), "In 700 feet, turn left onto East Wacker Drive")
        // Leaves ordinary words alone.
        XCTAssertEqual(SpokenText.expand("Drive to the destination"), "Drive to the destination")
        XCTAssertEqual(SpokenText.expand("Head east"), "Head east")
    }
}

final class GuidancePolicyTests: XCTestCase {
    let steps = [NavStep(instruction: "Head north on State St", atM: 0, kind: .depart),
                 NavStep(instruction: "Turn right onto Lake St", atM: 300, kind: .right),
                 NavStep(instruction: "Turn left onto Wabash Ave", atM: 1200, kind: .left),
                 NavStep(instruction: "Turn right onto Randolph St", atM: 1240, kind: .right),
                 NavStep(instruction: "Arrive", atM: 2000, kind: .arrive)]

    func testNoBurstAtStartAndClosePairsCombined() {
        var g = GuidanceTracker(steps: steps, routeLengthM: 2000, metric: false)
        var spoken: [String] = []
        if let d = g.departurePrompt() { spoken.append(d) }
        // Ride the whole route at 25 km/h (≈7 m/s), one fix per second.
        var m = 0.0
        while m <= 2000 {
            if let s = g.update(match: RouteMatch(alongM: m, offsetM: 2), accuracyM: 5, speedKmh: 25).speak { spoken.append(s) }
            m += 7
        }
        XCTAssertEqual(spoken, [
            "Head north on State St, then in 1000 feet, turn right onto Lake St.",
            "Turn right onto Lake St",
            "In 700 feet, turn left onto Wabash Ave.",
            "Turn left onto Wabash Ave, then turn right onto Randolph St",
            "Your destination is 700 feet ahead.",
            "You have arrived.",
        ])
        // Every maneuver is announced at most twice (heads-up + now), never in a burst at the start.
        XCTAssertEqual(spoken.filter { $0.contains("Lake St") }.count, 2)
        XCTAssertEqual(spoken.filter { $0.contains("Randolph") }.count, 1)
    }

    func testStepPositionsComeFromStepGeometry() {
        // Straight 2 km line north; Apple says step 1 is 520 m but its geometry starts at 500 m.
        let a = GeoPoint(lat: 41.88, lon: -87.63)
        let b = GeoPoint(lat: 41.88 + 2000 / 111_132, lon: -87.63)
        let path = RoutePath(points: [a, b])
        let at500 = path.point(atDistance: 500)!, at1500 = path.point(atDistance: 1500)!
        let steps = NavStep.fromRouteSteps([("", 0, a), ("Turn right onto X", 520, at500),
                                            ("Turn left onto Y", 1000, at1500), ("Arrive", 480, b)], path: path)
        XCTAssertEqual(steps.map(\.kind), [.right, .left, .arrive])
        XCTAssertEqual(steps[0].atM, 500, accuracy: 2)
        XCTAssertEqual(steps[1].atM, 1500, accuracy: 2)
        XCTAssertEqual(steps[2].atM, path.lengthM, accuracy: 0.01)
    }
}

final class StepConventionTests: XCTestCase {
    // North 500 m, right (east) 500 m, left (north) 500 m.
    let p0 = GeoPoint(lat: 41.98, lon: -88.08)
    lazy var c1 = GeoPoint(lat: p0.lat + 500 / 111_132, lon: p0.lon)
    lazy var c2 = GeoPoint(lat: c1.lat, lon: c1.lon + 500 / (111_320 * cos(c1.lat * .pi / 180)))
    lazy var end = GeoPoint(lat: c2.lat + 500 / 111_132, lon: c2.lon)
    lazy var path = RoutePath(points: [p0, c1, c2, end])

    func testTurnAngleSign() {
        XCTAssertEqual(path.turnAngle(atDistance: 500)!, 90, accuracy: 3)    // right
        XCTAssertEqual(path.turnAngle(atDistance: 1000)!, -90, accuracy: 3)  // left
        XCTAssertEqual(path.turnAngle(atDistance: 250)!, 0, accuracy: 1)
    }

    func testInstructionAtEndOfStepGeometry() {
        // Each step = the road you're on, its instruction = the turn at the end of it.
        let steps = NavStep.fromRouteSteps([
            (instruction: "Turn right onto Granville Ave", distanceM: 500, start: p0, end: c1),
            (instruction: "Turn left onto Cherry St", distanceM: 500, start: c1, end: c2),
            (instruction: "Arrive at Mr A's", distanceM: 500, start: c2, end: end),
        ], path: path)
        XCTAssertEqual(steps.map(\.kind), [.right, .left, .arrive])
        XCTAssertEqual(steps[0].atM, 500, accuracy: 3)
        XCTAssertEqual(steps[1].atM, 1000, accuracy: 3)
        XCTAssertEqual(steps[2].atM, path.lengthM, accuracy: 0.01)
    }

    func testInstructionAtStartOfStepGeometry() {
        // Each step = the turn, then the road after it.
        let steps = NavStep.fromRouteSteps([
            (instruction: "", distanceM: 0, start: p0, end: p0),
            (instruction: "Head north on Town Acres Ln", distanceM: 500, start: p0, end: c1),
            (instruction: "Turn right onto Granville Ave", distanceM: 500, start: c1, end: c2),
            (instruction: "Turn left onto Cherry St", distanceM: 500, start: c2, end: end),
            (instruction: "Arrive", distanceM: 0, start: end, end: end),
        ], path: path)
        XCTAssertEqual(steps.map(\.kind), [.depart, .right, .left, .arrive])
        XCTAssertEqual(steps[1].atM, 500, accuracy: 3)
        XCTAssertEqual(steps[2].atM, 1000, accuracy: 3)
    }

    func testDeparturePromptWithoutHeadStep() {
        let steps = [NavStep(instruction: "Turn right onto Granville Ave", atM: 500, kind: .right),
                     NavStep(instruction: "Arrive", atM: 1500, kind: .arrive)]
        var g = GuidanceTracker(steps: steps, routeLengthM: 1500, metric: false)
        XCTAssertEqual(g.departurePrompt(), "In a quarter mile, turn right onto Granville Ave.")
        // Nothing more until the turn itself.
        XCTAssertNil(g.update(match: RouteMatch(alongM: 200, offsetM: 1), accuracyM: 5, speedKmh: 25).speak)
        XCTAssertNil(g.update(match: RouteMatch(alongM: 400, offsetM: 1), accuracyM: 5, speedKmh: 25).speak)
        XCTAssertEqual(g.update(match: RouteMatch(alongM: 460, offsetM: 1), accuracyM: 5, speedKmh: 25).speak,
                       "Turn right onto Granville Ave")
    }
}
