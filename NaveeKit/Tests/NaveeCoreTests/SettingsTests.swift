import XCTest
@testable import NaveeCore

final class SettingsCatalogTests: XCTestCase {
    private func setting(_ key: String) -> ScooterSetting { SettingsCatalog.all.first { $0.key == key }! }
    /// Extract (cmd, payload) from an outbound write frame.
    private func parts(_ f: [UInt8]) -> (UInt8, [UInt8]) { (f[3], Array(f[5..<(5 + Int(f[4]))])) }

    private func assertFrame(_ f: [UInt8], _ cmd: UInt8, _ payload: [UInt8], _ msg: String = "") {
        let (c, p) = parts(f)
        XCTAssertEqual(c, cmd, msg); XCTAssertEqual(p, payload, msg)
        XCTAssertEqual(Array(f.prefix(3)), [0x55, 0xAA, 0x00], "header \(msg)")
        XCTAssertEqual(Array(f.suffix(2)), [0xFE, 0xFD], "footer \(msg)")
    }

    func testWireEncodings() throws {
        assertFrame(try setting("turn_sound").frame(1), 0x60, [1])
        assertFrame(try setting("traction_control").frame(0), 0x5f, [0])
        assertFrame(try setting("energy_recovery").frame(60), 0x53, [60])
        assertFrame(try setting("display_units").frame(0), 0x55, [0])
        assertFrame(try setting("range_algorithm").frame(4), 0x56, [4])
        assertFrame(try setting("charge_limit").frame(85), 0x6f, [4, 85])
        assertFrame(try setting("maximum_speed").frame(32), 0x6e, [1, 32])
    }

    /// Frames the official NAVEE app sent to the owner's UT5 MAX (PacketLogger capture, Dec 2026). Ours must match.
    func testUT5FramesMatchOfficialAppCapture() throws {
        let captured: [(String, Int, String)] = [
            ("hill_start_assist", 1, "55aa008102010184fefd"), ("hill_start_assist", 0, "55aa008102010083fefd"),
            ("parking_assist", 0, "55aa008102020084fefd"), ("parking_assist", 1, "55aa008102020185fefd"),
            ("hill_descent_control", 1, "55aa008102030186fefd"), ("hill_descent_control", 0, "55aa008102030085fefd"),
            ("line_light", 1, "55aa006d0304000174fefd"), ("line_light", 0, "55aa006d0304000073fefd"),
            ("line_pattern", 2, "55aa006d0304010276fefd"),
            ("line_color", 0, "55aa006d0304020075fefd"), ("line_boost_color", 1, "55aa006d0304030177fefd"),
            ("star_light", 1, "55aa006d0305000175fefd"), ("star_pattern", 1, "55aa006d0305010176fefd"),
            ("star_color", 1, "55aa006d0305020177fefd"), ("star_boost_color", 0, "55aa006d0305030077fefd"),
            ("low_power", 1, "55aa006f02050176fefd"), ("low_power", 0, "55aa006f02050075fefd"),
        ]
        for (key, v, hex) in captured {
            XCTAssertEqual(Hex.encode(try setting(key).frame(v, modelID: 25382)).lowercased(), hex, "\(key) = \(v)")
        }
        XCTAssertNil(try? setting("line_pattern").frame(3, modelID: 25382))   // only three modes
        XCTAssertNil(try? setting("star_color").frame(2, modelID: 25382))     // the UT5 MAX has two colors
    }

    /// A real status reply from the owner's UT5 MAX: strip light off in Sync with headlight, both strip colors red,
    /// star light off in Always On (ice blue standard, red Boost), power assist on, low battery mode off.
    func testUT5StatusFromCapture() throws {
        let raw = Hex.decode("55aa00702700010b0100001e03000000010000050001110010010000000000280000000000640000030000027efefd")!
        let store = ReadingStore()
        store.accept(try NaveeProtocol.parse(raw), nowMs: 1)
        let r = store.readings
        let expect: [String: Int] = [
            "lineLight": 0, "linePattern": 1, "lineColor": 1, "lineBoostColor": 1,
            "starLight": 0, "starPattern": 0, "starColor": 0, "starBoostColor": 1,
            "walkAssist": 0, "powerAssist": 1, "hillDescent": 0, "lowPowerRaw": 0,
        ]
        for (key, v) in expect { XCTAssertEqual(r.value(forReadback: key), v, key) }
    }

    func testDomainValidation() {
        XCTAssertFalse(setting("charge_limit").allows(83))   // not a 5% step option
        XCTAssertTrue(setting("charge_limit").allows(85))
        XCTAssertFalse(setting("turn_sound").allows(2))
        XCTAssertThrowsError(try setting("charge_limit").frame(83))
        XCTAssertThrowsError(try setting("energy_recovery").frame(45))
    }

    func testEvidenceFollowsVolt() {
        XCTAssertTrue(setting("lock").isConfirmed(for: 25382))           // confirmed on our UT5 MAX
        XCTAssertTrue(setting("lock").isConfirmed(for: 23452))            // confirmed on our ST3 Pro
        XCTAssertTrue(setting("traction_control").isConfirmed(for: 23452)) // a Volt owner confirmed it on an ST3 Pro
        XCTAssertTrue(setting("cruise_control").isConfirmed(for: 23452))
        XCTAssertEqual(setting("acceleration").evidence(for: 23452), .official)
    }

    func testModelFiltering() {
        let ut5 = SettingsCatalog.forModel(25382).map(\.key)
        let st3 = SettingsCatalog.forModel(23452).map(\.key)
        XCTAssertTrue(ut5.contains("maximum_speed"))
        XCTAssertTrue(ut5.contains("charge_limit"))
        XCTAssertTrue(st3.contains("acceleration"))                       // the official app offers it on the ST3 Pro
        XCTAssertTrue(st3.contains("traction_control"))
        XCTAssertFalse(st3.contains("charge_limit"))                      // hidden by the official app on the ST3 Pro
        // Model-specific values: the ST3 Pro's top speeds stop at 45.
        XCTAssertTrue(setting("maximum_speed").allows(30, modelID: 23452))   // 2.2.0 app: ST3 Pro 25/30/35/40
        XCTAssertFalse(setting("maximum_speed").allows(45, modelID: 23452))
        XCTAssertFalse(setting("maximum_speed").allows(50, modelID: 23452))
        XCTAssertTrue(setting("maximum_speed").allows(50, modelID: 25382))
        // An unmapped model gets Lock only, never another model's controls.
        XCTAssertEqual(SettingsCatalog.forModel(99999).map(\.key), ["lock"])
        XCTAssertEqual(SettingsCatalog.forModel(0).map(\.key), ["lock"])
    }

    func testProtocolRejectsNonSettingOpcodes() {
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x50, [1]))   // release not allowed
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x63, [1]))   // PIN not allowed
        XCTAssertThrowsError(try NaveeProtocol.settingWrite(0x6f, []))    // empty payload
        XCTAssertNoThrow(try NaveeProtocol.settingWrite(0x6f, [4, 90]))
    }
}

/// End-to-end: apply settings through a Session+FakeScooter and confirm the readings reflect them.
final class SettingsRoundTripTests: XCTestCase {
    final class Loop: SessionTransport {
        let scooter: FakeScooter; var session: Session!
        init(_ s: FakeScooter) { scooter = s }
        private var outbox: [[UInt8]] = []
        func send(_ f: [UInt8]) { outbox.append(f) }
        func pump() { while !outbox.isEmpty { let f = outbox.removeFirst(); let r = scooter.write(f); if !r.isEmpty { session.receive(r) } } }
    }

    func testApplySettingsReflectInReadings() {
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        let loop = Loop(FakeScooter(ownerIdentity: id))
        let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: 25382)
        loop.session = session
        session.start(); loop.pump()
        XCTAssertEqual(session.state, .ready)

        func set(_ key: String, _ v: Int) {
            session.receive(loop.scooter.rideFrame())     // a fresh "stopped" motion report
            session.poll(); loop.pump()                    // and a fresh status
            XCTAssertNil(session.change(SettingsCatalog.all.first { $0.key == key }!, to: v), key)
            loop.pump()
        }
        set("charge_limit", 80)
        set("traction_control", 1)
        set("turn_sound", 1)
        set("display_units", 0)
        set("energy_recovery", 90)
        set("maximum_speed", 40)

        let r = session.store.readings
        XCTAssertEqual(r.chargeLimitPercent, 80)
        XCTAssertEqual(r.tractionControlRaw, 1)
        XCTAssertEqual(r.turnSoundRaw, 1)
        XCTAssertEqual(r.metricUnits, false)       // 0 = miles
        XCTAssertEqual(r.energyRecoveryRaw, 90)
        XCTAssertEqual(r.maxSpeedRaw, 40)

        // The value()-for-readback helper the UI uses.
        XCTAssertEqual(r.value(forReadback: "chargeLimitPercent"), 80)
        XCTAssertEqual(r.value(forReadback: "metricUnits"), 0)

        // Lock duration (0x6F sub 2), read back at byte 34.
        XCTAssertEqual(session.store.readings.lockExpiryRaw, 2)
        set("lock_expiry", 3)
        XCTAssertEqual(session.store.readings.lockExpiryRaw, 3)
    }

    /// Off the UT5 MAX a scheduled start must be a whole local hour; on it any minute goes. PIN only where Volt knows it.
    func testChargeStartWholeHoursAndPinGate() {
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        func ready(_ model: Int) -> (Session, Loop) {
            let loop = Loop(FakeScooter(ownerIdentity: id))
            let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: model)
            loop.session = session
            session.start(); loop.pump()
            session.receive(loop.scooter.rideFrame()); session.poll(); loop.pump()
            return (session, loop)
        }
        let now: Int64 = 1_800_000_000 - 1_800_000_000 % 3600   // on the hour, UTC
        let (xt5, l1) = ready(24162)
        XCTAssertEqual(xt5.setChargeStart(unixSeconds: now + 2 * 3600 + 900, tzOffsetSeconds: 0, nowUnixSeconds: now), .outOfRange)
        XCTAssertNil(xt5.setChargeStart(unixSeconds: now + 2 * 3600, tzOffsetSeconds: 0, nowUnixSeconds: now))
        let (ut5, l2) = ready(25382)
        XCTAssertNil(ut5.setChargeStart(unixSeconds: now + 2 * 3600 + 900, tzOffsetSeconds: 0, nowUnixSeconds: now))
        let (n65, l3) = ready(22131)
        XCTAssertEqual(n65.setPin([1, 2, 3, 4]), .notOffered)
        XCTAssertEqual(n65.clearPin(), .notOffered)
        withExtendedLifetime([l1, l2, l3]) {}   // the session holds its transport unowned
    }

    /// The UT5 MAX's hill assists, low battery mode and strip/star lights go through the session and come back in
    /// the status reply under the readback keys the UI uses (the confirmation path).
    func testUT5AssistsAndLightsRoundTrip() {
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        let loop = Loop(FakeScooter(ownerIdentity: id))
        let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: 25382)
        loop.session = session
        session.start(); loop.pump()

        func set(_ key: String, _ v: Int) {
            session.receive(loop.scooter.rideFrame())
            session.poll(); loop.pump()
            let s = SettingsCatalog.setting(key)!
            XCTAssertNil(session.change(s, to: v), key)
            loop.pump()
            XCTAssertEqual(session.store.readings.value(forReadback: s.readback), v, key)
        }
        set("hill_start_assist", 1); set("parking_assist", 1); set("hill_descent_control", 1)
        set("parking_assist", 0)
        XCTAssertEqual(session.store.readings.hillAssistBits, 0b101)
        set("low_power", 1)
        set("line_light", 1); set("line_pattern", 2); set("line_color", 1); set("line_boost_color", 0)
        XCTAssertEqual(session.store.readings.stripLightByte, 0x82)
        XCTAssertEqual(session.store.readings.stripColorByte, 0x01)
        set("line_light", 0)
        XCTAssertEqual(session.store.readings.value(forReadback: "linePattern"), 2)   // the mode survives off
        set("star_light", 1); set("star_pattern", 1); set("star_boost_color", 1)
        XCTAssertEqual(session.store.readings.starLightByte, 0x81)
        XCTAssertEqual(session.store.readings.starColorByte, 0x10)
    }

    /// Demo mode can run as any known model: every control Cruisr offers that model (experiments included) goes
    /// through the session to the simulated scooter and is confirmed by the status reply, as on a real one.
    func testDemoConfirmsEveryControlOnEveryModel() {
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        var checked = 0
        for model in ModelCatalog.allModels {
            let scooter = FakeScooter(ownerIdentity: id)
            scooter.accelerationAtByte1 = ModelCatalog.settingsByteIsNotDriveMode(model.id)
            let loop = Loop(scooter)
            let session = Session(transport: loop, key: OwnerKey(bytes: id), modelID: model.id)
            loop.session = session
            session.start(); loop.pump()
            for s in SettingsCatalog.forModel(model.id, includeExperimental: true) {
                guard let rule = s.rule(for: model.id), !rule.gate.contains(.pinEnabled), s.key != "lock",
                      !(s.key == "acceleration" && !session.store.settingsByteIsAcceleration) else { continue }
                let values: [Int]
                switch s.kind(for: model.id) {
                case .toggle: values = [1, 0]
                case .choice(let o): values = o.map(\.value)
                case .level(let lo, let hi): values = [hi, lo]
                case .speedCap(let lo, let hi): values = [hi, lo, 0]
                case .ambient: values = [AmbientLight.code(color: 1, animation: 2), 0]
                }
                for v in values {
                    session.receive(loop.scooter.rideFrame())
                    session.poll(); loop.pump()
                    let at = "\(s.key) = \(v) on \(model.name) (\(model.id))"
                    XCTAssertNil(session.change(s, to: v), at)
                    loop.pump()
                    if s.readback != nil {
                        XCTAssertEqual(session.store.readings.value(forReadback: s.readback), v, at)
                    }
                    checked += 1
                }
            }
            withExtendedLifetime(loop) {}
        }
        XCTAssertGreaterThan(checked, 500)
        XCTAssertEqual(Set(ModelCatalog.allModels.map(\.id)).count, ModelCatalog.allModels.count)
    }

    func testLockExpiryFrames() throws {
        let s = SettingsCatalog.setting("lock_expiry")!
        XCTAssertEqual(Hex.encode(try s.frame(1, modelID: 25382)).lowercased(), "55aa006f02020173fefd")
        XCTAssertEqual(Hex.encode(try s.frame(3, modelID: 23452)).lowercased(), "55aa006f02020375fefd")
        XCTAssertThrowsError(try s.frame(0, modelID: 25382))
        XCTAssertThrowsError(try s.frame(4, modelID: 25382))
    }

    /// On the ST3 Pro the settings read's byte 1 is Eco/Turbo, not the drive mode (Volt).
    func testST3ProSettingsByteIsAcceleration() {
        var d = [UInt8](repeating: 0, count: 40); d[1] = 5
        let frame = try! NaveeProtocol.parse(NaveeProtocol.encode(cmd: Command.readVehicle, data: [0] + d, lengthPresent: true, flag: 0))
        let st3 = ReadingStore(); st3.settingsByteIsAcceleration = true
        st3.accept(frame, nowMs: 1)
        XCTAssertEqual(st3.readings.accelerationRaw, 5)
        XCTAssertNil(st3.readings.drivingModeRaw)
        let ut5 = ReadingStore()
        ut5.accept(frame, nowMs: 1)
        XCTAssertNil(ut5.readings.accelerationRaw)
        XCTAssertEqual(ut5.readings.drivingModeRaw, 5)
        let id: [UInt8] = [0x88, 1, 2, 3, 4, 5]
        XCTAssertTrue(Session(transport: Loop(FakeScooter(ownerIdentity: id)), key: OwnerKey(bytes: id), modelID: 23452)
                        .store.settingsByteIsAcceleration)
    }

    func testNoSpeedCapControls() {
        // Dropped Dec 2026: Top speed is the only speed control, on every model.
        XCTAssertNil(SettingsCatalog.setting("speed_limit"))
        XCTAssertNil(SettingsCatalog.setting("drive_speed_limit"))
        XCTAssertFalse(SettingsCatalog.forModel(23452, includeExperimental: true).map(\.key).contains("speed_limit"))
    }

    func testExperimentalSwitchOnlyWhenSomethingIsBehindIt() {
        XCTAssertTrue(SettingsCatalog.hasExperimental(25382))    // UT5 MAX: Acceleration
        XCTAssertFalse(SettingsCatalog.hasExperimental(23452))   // ST3 Pro: nothing experimental
        XCTAssertTrue(SettingsCatalog.hasExperimental(24182))    // GT3 Max: Volt offers hill assist as experiments
        XCTAssertFalse(SettingsCatalog.hasExperimental(25472))   // UT5 Ultra: everything is official
        XCTAssertFalse(SettingsCatalog.hasExperimental(0))       // unknown model: Lock only
    }

    func testUnitConversion() {
        // 20 km/h ≈ 12.4 mph; metric passes through unchanged.
        XCTAssertEqual(Units.speedValue(20, metric: true), 20, accuracy: 0.001)
        XCTAssertEqual(Units.speedValue(20, metric: false), 12.427, accuracy: 0.01)
        XCTAssertEqual(Units.speed(20, metric: false, decimals: 0), "12 mph")
        XCTAssertEqual(Units.speed(20, metric: true, decimals: 0), "20 km/h")
        XCTAssertEqual(Units.distance(10, metric: false, decimals: 1), "6.2 mi")
        XCTAssertEqual(Units.speed(nil, metric: false), nil)
    }
}


final class DemoTests: XCTestCase {
    func testRidingDrainsBatteryAndMovesSpeed() {
        let s = FakeScooter(ownerIdentity: [0x88,1,2,3,4,5])
        s.demo.riding = true
        let startPct = s.demo.batteryPct
        for _ in 0..<40 { s.tick(seconds: 1) }
        XCTAssertGreaterThan(s.demo.speedKmh, 0)
        XCTAssertLessThan(s.demo.batteryPct, startPct)     // drained while riding
        XCTAssertGreaterThan(s.demo.tripKm, 0)
    }

    func testChargingRaisesBatteryAndFlipsCurrentSign() {
        let s = FakeScooter(ownerIdentity: [0x88,1,2,3,4,5])
        s.demo.batteryPct = 50; s.demo.charging = true
        s.tick(seconds: 1)
        XCTAssertEqual(s.demo.batteryPct, 51)
        XCTAssertLessThan(s.demo.currentMa, 0)             // charging draws negative
    }

    func testRideFrameParsesIntoReadings() {
        let s = FakeScooter(ownerIdentity: [0x88,1,2,3,4,5])
        s.demo.riding = true
        for _ in 0..<10 { s.tick(seconds: 1) }
        let frame = try! NaveeProtocol.parse(s.rideFrame())
        let store = ReadingStore()
        store.accept(frame, nowMs: 100)
        XCTAssertNotNil(store.readings.speedKmh)
        XCTAssertNotNil(store.readings.odometerKm)
    }
}

final class EstimatesTests: XCTestCase {
    func testChargeTime() {
        // 50% -> 90% = 40% of 13.5 Ah = 5.4 Ah at 2.4 A ≈ 2.25 h ≈ 135 min.
        let m = Estimates.minutesToChargeLimit(percent: 50, limit: 90, amps: -2.4)
        XCTAssertNotNil(m); XCTAssertEqual(m!, 135, accuracy: 2)
        XCTAssertNil(Estimates.minutesToChargeLimit(percent: 90, limit: 90, amps: -2.4)) // already at target
        XCTAssertNil(Estimates.minutesToChargeLimit(percent: 50, limit: 90, amps: 1.0))  // not charging
    }
    func testHumanDuration() {
        XCTAssertEqual(Estimates.humanDuration(minutes: 45), "45m")
        XCTAssertEqual(Estimates.humanDuration(minutes: 60), "1h")
        XCTAssertEqual(Estimates.humanDuration(minutes: 135), "2h 15m")
    }
    func testRange() {
        XCTAssertEqual(Estimates.rangeKm(percent: 50, fullRangeKm: 45)!, 22.5, accuracy: 0.01)
        XCTAssertNil(Estimates.rangeKm(percent: nil, fullRangeKm: 45))
    }
}

final class TopSpeedAdvisoryTests: XCTestCase {
    func testGT5MaxAbove40NeedsAcknowledgement() {
        XCTAssertTrue(TopSpeedAdvisory.needsAcknowledgement(model: 25462, kmh: 45))
        XCTAssertTrue(TopSpeedAdvisory.needsAcknowledgement(model: 25463, kmh: 45))
        XCTAssertFalse(TopSpeedAdvisory.needsAcknowledgement(model: 25462, kmh: 40))
        XCTAssertFalse(TopSpeedAdvisory.needsAcknowledgement(model: 25382, kmh: 50))   // UT5 MAX: 50 is official
        XCTAssertEqual(TopSpeedAdvisory.officialMaxKmh(forModel: 25462), 40)
        XCTAssertNil(TopSpeedAdvisory.officialMaxKmh(forModel: 23452))
    }
}
