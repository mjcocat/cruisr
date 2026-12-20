import XCTest
@testable import NaveeCore

final class RangeEstimateModeTests: XCTestCase {
    func testRawValuesMatchTheScooterSetting() {
        let choices = SettingsCatalog.setting("range_algorithm")!
        for mode in RangeEstimateMode.allCases {
            XCTAssertNoThrow(try choices.frame(mode.rawValue), "\(mode)")
        }
        XCTAssertEqual(RangeEstimateMode(raw: 0), .theoretical)
        XCTAssertEqual(RangeEstimateMode(raw: 4), .eco)
        XCTAssertEqual(RangeEstimateMode(raw: nil), .actualRiding)
        XCTAssertEqual(RangeEstimateMode(raw: 99), .actualRiding)
    }

    func testTheoreticalDropsTheLearnedFactor() {
        XCTAssertEqual(RangeEstimateMode.theoretical.learnedFactor(1.3), 1.0)
        XCTAssertEqual(RangeEstimateMode.actualRiding.learnedFactor(1.3), 1.3)
        XCTAssertEqual(RangeEstimateMode.eco.learnedFactor(1.3), 1.3)
    }

    func testDriveModesSetTheSpeed() {
        XCTAssertEqual(RangeEstimateMode.actualRiding.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40), 25)
        XCTAssertEqual(RangeEstimateMode.theoretical.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40), 25)
        XCTAssertEqual(RangeEstimateMode.eco.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40), 15)
        XCTAssertEqual(RangeEstimateMode.dMode.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40), 22)
        XCTAssertEqual(RangeEstimateMode.sport.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40), 36, accuracy: 0.01)
        XCTAssertEqual(RangeEstimateMode.sport.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: nil), 30)
    }

    func testEcoReachesFurtherThanSport() {
        let model = EnergyModel(profile: .defaults(forModel: 23452))
        let pack = PackState(percent: 100)
        let planner = ReachPlanner(model: model, reservePercent: 5)
        let eco = planner.gridRadiusM(pack: pack, cruiseKmh: RangeEstimateMode.eco.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40))
        let sport = planner.gridRadiusM(pack: pack, cruiseKmh: RangeEstimateMode.sport.cruiseKmh(riderCruiseKmh: 25, topSpeedSettingKmh: 40))
        XCTAssertGreaterThan(eco, sport)
    }
}
