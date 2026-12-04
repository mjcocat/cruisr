import XCTest
import Foundation
@testable import NaveeCore

/// Replays Volt's parity cases (Parity/NOTICE.txt): what Volt's Android Java computes for frames, the owner
/// check's challenge replies, parsing, the stream decoder, the advertised model ID, and the per-model control
/// rules and value domains. A difference here means NaveeKit would talk to the scooter differently from Volt.
final class ParityTests: XCTestCase {
    private func load(_ name: String) throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Parity/\(name)")
        return try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
    }
    private func hex(_ s: String) -> [UInt8] { Hex.decode(s)! }
    private func hex(_ b: [UInt8]) -> String { Hex.encode(b).lowercased() }
    private func style(_ c: NaveeProtocol.ChecksumStyle?) -> String? {
        switch c { case .standard?: return "STANDARD"; case .afterHeader?: return "AFTER_HEADER"; case nil: return nil }
    }

    // MARK: frames-v1.json

    func testOutboundFrames() throws {
        let cases = try load("frames-v1.json")["outbound"] as! [[String: Any]]
        XCTAssertFalse(cases.isEmpty)
        for c in cases {
            let expect = c["expect"] as! String
            if c["kind"] as! String == "auth" {
                let f = try NaveeProtocol.auth(identity: hex(c["identity"] as! String), keyIndex: c["keyIndex"] as! Int,
                                               role: c["role"] as! Int, encryptedFlag: c["encrypted"] as! Bool)
                XCTAssertEqual(hex(f), expect)
            } else {
                let cmd = UInt8(c["cmd"] as! Int), payload = hex(c["payload"] as! String)
                let f = payload.isEmpty ? try NaveeProtocol.read(cmd) : try NaveeProtocol.write(cmd, payload)
                XCTAssertEqual(hex(f), expect, "cmd \(cmd)")
            }
        }
    }

    func testRefusedFrames() throws {
        for c in try load("frames-v1.json")["refused"] as! [[String: Any]] {
            let cmd = UInt8(c["cmd"] as! Int), payload = hex(c["payload"] as! String)
            XCTAssertThrowsError(try NaveeProtocol.write(cmd, payload), "cmd \(cmd) payload \(payload) should be refused")
        }
    }

    func testChallengeReplies() throws {
        let cases = try load("frames-v1.json")["challenge"] as! [[String: Any]]
        XCTAssertGreaterThan(cases.count, 100)
        for c in cases {
            let n = c["notification"] as! String, k = c["keyIndex"] as! Int
            let reply: [UInt8]? = (try? NaveeProtocol.parse(hex(n))).flatMap { try? NaveeProtocol.challengeResponse(to: $0, keyIndex: k) }
            XCTAssertEqual(reply.map(hex), c["expect"] as? String, "\(n) key \(k)")
        }
    }

    func testParse() throws {
        for c in try load("frames-v1.json")["parse"] as! [[String: Any]] {
            let packet = c["packet"] as! String
            let frame = try? NaveeProtocol.parse(hex(packet))
            guard let e = c["expect"] as? [String: Any] else { XCTAssertNil(frame, packet); continue }
            XCTAssertEqual(frame?.cmd, UInt8(e["cmd"] as! Int), packet)
            XCTAssertEqual(frame?.flag, UInt8(e["flag"] as! Int), packet)
            XCTAssertEqual(frame.map { hex($0.data) }, e["data"] as? String, packet)
            XCTAssertEqual(style(frame?.checksum), e["checksum"] as? String, packet)
        }
    }

    func testStreamDecoder() throws {
        for (n, run) in (try load("frames-v1.json")["decoder"] as! [[[String: Any]]]).enumerated() {
            var d = NaveeProtocol.Decoder()
            for (i, step) in run.enumerated() {
                let frames = d.feed(hex(step["chunk"] as! String))
                let e = step["expect"] as! [String: Any]
                let want = e["frames"] as! [[String: Any]]
                let at = "run \(n) step \(i)"
                XCTAssertEqual(frames.count, want.count, at)
                for (f, w) in zip(frames, want) {
                    XCTAssertEqual(f.cmd, UInt8(w["cmd"] as! Int), at)
                    XCTAssertEqual(hex(f.data), w["data"] as! String, at)
                    XCTAssertEqual(style(f.checksum), w["checksum"] as? String, at)
                }
                XCTAssertEqual(d.bufferedBytes, e["buffered"] as! Int, at)
                XCTAssertEqual(d.rejectedBytes, e["rejected"] as! Int, at)
                XCTAssertEqual(d.invalidFrames, e["invalid"] as! Int, at)
                XCTAssertEqual(style(d.checksum), e["checksum"] as? String, at)
            }
        }
    }

    // MARK: models-v1.json

    func testAdvertisedModelID() throws {
        for c in try load("models-v1.json")["advertised"] as! [[String: Any]] {
            let m = c["manufacturerData"] as! String
            let e = c["expect"] as! [String: Any]
            let ad = AdvertisementParser.fromManufacturerData(hex(m))
            XCTAssertEqual(ad.map { String($0.productID) }, e["pid"] as? String, m)
            XCTAssertEqual(ad?.marker, e["marker"] as? Int, m)
            // The address is the six bytes after the model ID, when present.
            let bytes = hex(m)
            XCTAssertEqual(ad?.address, bytes.count >= 9 ? Array(bytes[3..<9]) : nil, m)
        }
    }

    // MARK: controls-trim.json

    /// Where we knowingly differ from Volt's value domains (documented in docs/navee-app-2.2.0.md).
    private let allowedDomainDifferences: [String: ClosedRange<Int>] = [
        // We let the drive-mode cap go up to the overall-limit ceiling (Settings.swift); Volt stops at 20.
        "drive_speed_limit": 21...32,
    ]
    /// Controls whose value list we take from the official 2.2.0 app instead of Volt's export, per model.
    private let appOverridesVolt: [String: Set<Int>] = [
        // The 2.2.0 app offers the ST3 Pro 25/30/35/40; Volt's export had 25/32/40/45.
        "maximum_speed": [23452],
    ]

    private func gate(_ names: [String]) -> Gate {
        var g: Gate = []
        for n in names {
            switch n {
            case "FRESH_STATUS": g.insert(.freshStatus)
            case "STATIONARY", "MOTION_REPORT": g.insert(.stationary)
            case "UNLOCKED": g.insert(.unlocked)
            case "FIRMWARE_READ": g.insert(.firmwareRead)
            default: break   // NO_WARNING: no warning frames are parsed yet; the stationary check covers riding.
            }
        }
        return g
    }

    func testControlRulesMatchVolt() throws {
        let trim = try load("controls-trim.json")
        let models = trim["models"] as! [String: [String: Any]]
        for (pidText, model) in models {
            let pid = Int(pidText)!
            let rules = model["rules"] as! [String: [String: [String: Any]]]
            for (key, views) in rules {
                let def = views["default"]!, lab = views["experimental"]!
                let ours = SettingsCatalog.setting(key)?.rules[pid]
                let at = "\(key) on \(pid)"
                guard let ours else { continue }   // a control we don't offer is always fine
                if SettingsCatalog.unmappedExperiments[key]?.contains(pid) == true {
                    // Our own experiment where Volt has no mapping: must stay experimental and fully gated.
                    XCTAssertEqual(def["support"] as? String, "UNKNOWN_MAPPING", "\(at): Volt now maps this; follow Volt")
                    XCTAssertEqual(ours.evidence, .experimental, at)
                    XCTAssertTrue(ours.gate.isSuperset(of: [.freshStatus, .stationary]), at)
                    continue
                }
                let volt: [String: Any]
                switch (def["support"] as! String, def["evidence"] as! String) {
                case ("KNOWN_ENCODING", "VOLT_VERIFIED"):
                    XCTAssertEqual(ours.evidence, .confirmed, at); volt = def
                case ("KNOWN_ENCODING", "VOLT_LAB"):
                    XCTAssertEqual(ours.evidence, .experimental, at); volt = def
                case ("KNOWN_ENCODING", _):
                    let ownConfirmed = SettingsCatalog.confirmedOnOwnHardware[key]?.contains(pid) == true
                    XCTAssertEqual(ours.evidence, ownConfirmed ? .confirmed : .official, at); volt = def
                default:
                    // Volt hides it by default: we may only offer it as an experiment Volt also offers.
                    XCTAssertEqual(lab["support"] as? String, "KNOWN_ENCODING", "\(at): Volt never offers this")
                    XCTAssertEqual(ours.evidence, .experimental, at); volt = lab
                }
                let needed = gate(volt["gate"] as! [String])
                XCTAssertTrue(ours.gate.isSuperset(of: needed), "\(at): gate \(ours.gate) lacks Volt's \(needed)")
            }
        }
    }

    func testControlFramesMatchVolt() throws {
        let trim = try load("controls-trim.json")
        let models = trim["models"] as! [String: [String: Any]]
        let variants = trim["variants"] as! [String: [String: Any]]
        var checked = 0
        for setting in SettingsCatalog.all {
            for pid in setting.rules.keys {
                guard let rules = (models[String(pid)]!["rules"] as! [String: [String: [String: Any]]])[setting.key] else {
                    XCTAssertTrue(SettingsCatalog.fromOwnCaptures.contains(setting.key), "\(setting.key) isn't in Volt's export")
                    continue
                }
                var variantID = (rules["default"]!["support"] as! String) == "KNOWN_ENCODING"
                    ? rules["default"]!["variant"] as! String : rules["experimental"]!["variant"] as! String
                if SettingsCatalog.unmappedExperiments[setting.key]?.contains(pid) == true {
                    variantID = "\(setting.key).ut5"   // the UT5 MAX's command, which the experiment reuses
                }
                let cases = variants[variantID]!["cases"] as! [[String: Any]]
                if appOverridesVolt[setting.key]?.contains(pid) == true { continue }
                for c in cases {
                    let v = c["value"] as! Int
                    let at = "\(setting.key) = \(v) on \(pid) (\(variantID))"
                    let ourFrame = try? setting.frame(v, modelID: pid)
                    if c["accepted"] as! Bool {
                        XCTAssertEqual(ourFrame.map(hex), c["frame"] as? String, at)
                    } else if allowedDomainDifferences[setting.key]?.contains(v) != true {
                        XCTAssertNil(ourFrame, "\(at): Volt refuses this value")
                    }
                    checked += 1
                }
            }
        }
        XCTAssertGreaterThan(checked, 300)
    }

    /// Every control Volt verified on the ST3 Pro is one we offer it, and the controls the official app hides
    /// on the ST3 Pro aren't offered by default.
    func testST3ProLineUp() {
        let st3 = Set(SettingsCatalog.forModel(23452).map(\.key))
        XCTAssertTrue(st3.isSuperset(of: ["traction_control", "turn_sound", "display_units", "range_algorithm"]))
        XCTAssertTrue(st3.isDisjoint(with: ["charge_limit", "drive_speed_limit", "speed_limit"]))   // not by default
    }
}
