import XCTest
@testable import NaveeCore

/// Volt's rules for the models we can't test ourselves (VoltModelRules.swift, generated). ParityTests checks every
/// rule against Volt's export; these pin the choices on top of it.
final class VoltReportedModelsTests: XCTestCase {
    let gt3 = 24182, gt5 = 25462, n65 = 22131, xt5 = 24162, uux = 25852

    func testEveryCatalogModelHasRules() {
        let mapped = Set(SettingsCatalog.mappedModels)
        for id in ModelCatalog.known.keys where id != 23531 {   // P50: Volt's export maps nothing for it beyond Lock
            XCTAssertTrue(mapped.contains(id), "\(id) \(ModelCatalog.name(for: id)) has no rules")
        }
    }

    func testOwnerModelsStayHandChecked() {
        // The generated table never overrides the owner's two models.
        XCTAssertNil(VoltModelRules.rules.values.first { $0[25382] != nil || $0[23452] != nil })
        XCTAssertEqual(SettingsCatalog.setting("maximum_speed")!.rule(for: 23452)!.evidence, .official)
    }

    func testGT3MaxLineUp() {
        let keys = Set(SettingsCatalog.forModel(gt3).map(\.key))
        XCTAssertEqual(keys, ["lock", "proximity_key", "lock_expiry", "cruise_control", "traction_control", "energy_recovery",
                              "maximum_speed", "start_speed", "overspeed_control", "headlight", "auto_sensor", "turn_sound",
                              "display_units", "range_algorithm"])
        // Volt's Experimental switch adds the three hill assists and the prompt sound (lab-only on the GT3 Max) and
        // the overall speed limit, which Cruisr doesn't offer. Power assist isn't offered either: it needs a Boost
        // button, which the GT3 Max lacks (a tester's scooter refused it, Dec 2026).
        let lab = Set(SettingsCatalog.forModel(gt3, includeExperimental: true).map(\.key)).subtracting(keys)
        XCTAssertEqual(lab, ["hill_start_assist", "hill_descent_control", "prompt_tone"])
        let top = SettingsCatalog.setting("maximum_speed")!
        XCTAssertTrue(top.allows(32, modelID: gt3))
        XCTAssertFalse(top.allows(40, modelID: gt3))
        XCTAssertTrue(top.rule(for: gt3)!.gate.contains(.firmwareRead))
        XCTAssertFalse(SettingsCatalog.setting("range_algorithm")!.allows(1, modelID: gt3))   // no "actual riding"
        XCTAssertTrue(SettingsCatalog.setting("energy_recovery")!.allows(0, modelID: gt3))    // has Off
    }

    func testModelSpecificValues() {
        let top = SettingsCatalog.setting("maximum_speed")!
        XCTAssertTrue(top.allows(45, modelID: gt5)); XCTAssertFalse(top.allows(50, modelID: gt5))
        XCTAssertTrue(top.allows(70, modelID: uux))
        XCTAssertFalse(SettingsCatalog.setting("energy_recovery")!.allows(0, modelID: gt5))   // no Off
        XCTAssertTrue(SettingsCatalog.setting("range_algorithm")!.allows(1, modelID: n65))
        XCTAssertEqual(SettingsCatalog.setting("cruise_control")!.evidence(for: gt5), .confirmed)   // Volt verified
        XCTAssertEqual(SettingsCatalog.setting("lock")!.evidence(for: n65), .confirmed)
    }

    func testScheduledChargingFollowsVolt() {
        // The UT5 MAX and the eight models the official app offers it on; never the ST3 Pro.
        let models = Set(SettingsCatalog.setting("timed_charging")!.rules.keys)
        XCTAssertEqual(models.count, 9)
        XCTAssertTrue(models.isSuperset(of: [25382, xt5]))
        XCTAssertFalse(models.contains(23452))
        XCTAssertNotNil(SettingsCatalog.setting("charge_limit")!.rule(for: xt5))
        // Off the UT5 MAX the start time is a whole local hour.
        XCTAssertTrue(Session.chargeStartAnyMinute(25382))
        XCTAssertFalse(Session.chargeStartAnyMinute(xt5))
    }

    func testPinOnlyWhereVoltKnowsIt() {
        XCTAssertTrue(SettingsCatalog.offersPin(25382))
        XCTAssertTrue(SettingsCatalog.offersPin(23452))
        XCTAssertTrue(SettingsCatalog.offersPin(gt3))
        XCTAssertFalse(SettingsCatalog.offersPin(n65))   // N65i: Volt has no PIN command for it
        XCTAssertFalse(SettingsCatalog.offersPin(99999))
    }

    func testOwnerModelsGetOnlyWhatTheOfficialAppShows() {
        let st3 = Set(SettingsCatalog.forModel(23452, includeExperimental: true).map(\.key))
        XCTAssertTrue(st3.contains("overspeed_control"))   // the official app offers it on the ST3 Pro
        XCTAssertEqual(SettingsCatalog.setting("overspeed_control")!.evidence(for: 23452), .official)
        XCTAssertFalse(st3.contains("prompt_tone"))         // refused by the owner's ST3 Pro
        XCTAssertFalse(st3.contains("hill_start_assist"))   // Volt lab only; the official app hides it
        let ut5 = Set(SettingsCatalog.forModel(25382, includeExperimental: true).map(\.key))
        for key in ["dual_drive", "long_range_mode", "overspeed_control", "prompt_tone"] {
            XCTAssertFalse(ut5.contains(key), "\(key): Volt lab only on the UT5 MAX")
        }
    }

    func testSettingsByteIsNotDriveMode() {
        for id in [gt3, gt5, 23452] { XCTAssertTrue(ModelCatalog.settingsByteIsNotDriveMode(id), "\(id)") }
        for id in [25382, n65, xt5, uux] { XCTAssertFalse(ModelCatalog.settingsByteIsNotDriveMode(id), "\(id)") }
    }

    func testUnknownModelStillLockOnly() {
        XCTAssertEqual(SettingsCatalog.forModel(99999).map(\.key), ["lock"])
    }
}
