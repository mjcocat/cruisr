import XCTest
@testable import NaveeCore

final class ChargeRecordingTests: XCTestCase {
    func testTrackerStartsSamplesAndEnds() {
        var tr = ChargeTracker()
        func s(_ t: Double, _ pct: Int) -> ChargeSample { ChargeSample(t: t, pct: pct, voltage: 50, current: -3) }
        XCTAssertEqual(tr.update(s(0, 40), charging: true), .none)
        XCTAssertEqual(tr.update(s(10, 40), charging: true), .none)
        XCTAssertEqual(tr.update(s(21, 40), charging: true), .started)
        XCTAssertEqual(tr.update(s(31, 40), charging: true), .none)       // 10 s, same %
        XCTAssertEqual(tr.update(s(35, 41), charging: true), .sampled)    // a new percent
        XCTAssertEqual(tr.update(s(70, 41), charging: true), .sampled)    // 35 s later
        // A brief blip of no current doesn't end it…
        XCTAssertEqual(tr.update(s(80, 41), charging: false), .none)
        XCTAssertEqual(tr.update(s(100, 42), charging: true), .sampled)
        // …90 s without charging does.
        XCTAssertEqual(tr.update(s(110, 42), charging: false), .none)
        XCTAssertEqual(tr.update(s(201, 42), charging: false), .ended)
        XCTAssertFalse(tr.active)
        XCTAssertEqual(tr.reset(), .none)
    }

    func testSessionBelongsToScooter() {
        var a = ChargeSession(id: "a", scooterName: "Blue", scooterSerial: " n7ab12\u{0}", modelID: 1, startedAt: 0)
        XCTAssertTrue(a.isFrom(serial: "N7AB12", name: "Other"))      // serial wins, normalized
        XCTAssertFalse(a.isFrom(serial: "N7AB99", name: "Blue"))      // a different serial isn't saved by the name
        a.scooterSerial = nil                                         // logged before the serial was read
        XCTAssertTrue(a.isFrom(serial: "N7AB99", name: "Blue"))
        XCTAssertFalse(a.isFrom(serial: "N7AB99", name: "Red"))
        XCTAssertFalse(a.isFrom(serial: "N7AB99", name: nil))
    }

    func testDetector() {
        XCTAssertTrue(ChargeDetector.isCharging(current: -1.2, chargingState: nil))
        XCTAssertTrue(ChargeDetector.isCharging(current: nil, chargingState: 1))
        XCTAssertFalse(ChargeDetector.isCharging(current: -0.1, chargingState: 0))   // idle noise
        XCTAssertFalse(ChargeDetector.isCharging(current: 4, chargingState: nil))    // riding
    }

    func testAnalysisOfSampleCharge() {
        let a = ChargeAnalysis(SampleCharge.make(startedAt: 1_796_000_000, fromPct: 28, ratedAh: 13.5))
        XCTAssertEqual(a.pctAdded, 72)
        // 13.5 Ah at ~50 V ≈ 670 Wh pack; 72 % of it ≈ 480 Wh.
        XCTAssertEqual(a.energyWh ?? 0, 480, accuracy: 40)
        XCTAssertEqual(a.measuredPackWh ?? 0, 670, accuracy: 60)
        // Bulk at 3 A on 13.5 Ah ≈ 22 %/h; the top band at 1 A ≈ 7.4 %/h.
        XCTAssertEqual(a.ratePctPerHour[.bulk] ?? 0, 22.2, accuracy: 1.5)
        XCTAssertEqual(a.ratePctPerHour[.top] ?? 0, 7.4, accuracy: 1)
        XCTAssertEqual(a.peakPowerW ?? 0, 3 * (44 + 79 * 0.106), accuracy: 2)
        XCTAssertLessThanOrEqual(a.series().count, 201)
    }

    func testEstimateWithoutHistoryUsesLiveCurrentAndTaper() {
        let m = ChargeRateModel(history: [])
        // 3 A into 13.5 Ah ≈ 22.2 %/h. 50→80: 1.35 h; 80→90 at 60 %: 0.75 h; 90→100 at 35 %: 1.29 h ≈ 204 min.
        let minutes = m.minutesToTarget(pct: 50, target: 100, amps: -3, ratedAh: 13.5) ?? 0
        XCTAssertEqual(minutes, 204, accuracy: 6)
        // To an 80 % limit only the bulk band counts.
        XCTAssertEqual(m.minutesToTarget(pct: 50, target: 80, amps: -3, ratedAh: 13.5) ?? 0, 81, accuracy: 2)
        XCTAssertNil(m.minutesToTarget(pct: 90, target: 90, amps: -3, ratedAh: 13.5))
    }

    func testEstimateLearnsFromHistory() {
        let history = (0..<3).map { ChargeAnalysis(SampleCharge.make(startedAt: Double($0) * 100_000)) }
        let m = ChargeRateModel(history: history)
        XCTAssertEqual(m.learned[.bulk] ?? 0, 22.2, accuracy: 1.5)
        // In the top band now at 1 A: the live pace already reflects the taper.
        let topNow = m.minutesToTarget(pct: 95, target: 100, amps: -1, ratedAh: 13.5) ?? 0
        XCTAssertEqual(topNow, 5 / 7.4 * 60, accuracy: 4)
        // No live current: history alone.
        let fromHistory = m.minutesToTarget(pct: 50, target: 100, amps: nil, ratedAh: nil) ?? 0
        let truth = Double(ChargeAnalysis(SampleCharge.make(startedAt: 0, fromPct: 50)).durationS) / 60
        XCTAssertEqual(fromHistory, truth, accuracy: truth * 0.1)
    }

    func testTargetHonoursLimit() {
        var s = SampleCharge.make(startedAt: 0)
        XCTAssertEqual(s.targetPct, 100)
        s.limitPct = 0
        XCTAssertEqual(s.targetPct, 100)
        s.limitPct = 85
        XCTAssertEqual(s.targetPct, 85)
    }

    func testCodable() throws {
        let s = SampleCharge.make(startedAt: 1_796_000_000)
        XCTAssertEqual(try JSONDecoder().decode(ChargeSession.self, from: JSONEncoder().encode(s)), s)
    }
}
