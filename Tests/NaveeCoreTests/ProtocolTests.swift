import XCTest
@testable import NaveeCore

/// Fixtures copied from Volt's ProtocolTest.java (OEM frames and independent AES vectors), so a passing
/// run here means the Swift port is byte-for-byte compatible with the Android app that talks to the scooter.
final class ProtocolTests: XCTestCase {
    private func hex(_ s: String) -> [UInt8] { Hex.decode(s)! }

    /// Build a notification the way the scooter would, with a standard checksum.
    private func notification(_ cmd: UInt8, _ data: [UInt8]) -> [UInt8] {
        var r: [UInt8] = [0x55, 0xAA, 0, cmd, UInt8(data.count)] + data
        r.append(NaveeProtocol.checksum(r[0..<r.count]))
        r += [0xFE, 0xFD]
        return r
    }

    func testOutboundFramesMatchOem() throws {
        XCTAssertEqual(Hex.encode(try NaveeProtocol.read(0x70)), "55aa00706ffefd")
        XCTAssertEqual(Hex.encode(try NaveeProtocol.read(0x73)), "55aa007372fefd")
        XCTAssertEqual(Hex.encode(try NaveeProtocol.read(0x74)), "55aa007473fefd")
        XCTAssertEqual(Hex.encode(NaveeProtocol.lock(true)), "55aa0051010152fefd")
        XCTAssertEqual(Hex.encode(NaveeProtocol.lock(false)), "55aa0051010051fefd")
        XCTAssertEqual(Hex.encode(try NaveeProtocol.auth(identity: hex("860012345678"), keyIndex: 3, role: 0)),
                       "55aa003009030086001234567800d5fefd")
        XCTAssertEqual(Hex.encode(try NaveeProtocol.auth(identity: hex("860012345678"), keyIndex: 3, role: 1)),
                       "55aa003009030186001234567800d6fefd")
        XCTAssertEqual(Hex.encode(try NaveeProtocol.auth(identity: hex("860012345678"), keyIndex: 3, role: 0, encryptedFlag: true)),
                       "55aa013009030086001234567800d6fefd")
    }

    func testAesChallengeMatchesIndependentVectors() throws {
        // AES-128-ECB of plaintext 000102…0f under each of the five app keys.
        let expected = [
            "55aa0031101466752c7f159722b2410a6a94875538b7fefd",
            "55aa003110c8c0526bdd6b5d9d9214d15c89042f98eefefd",
            "55aa003110653dbf363ad1b7a5d22fc7bfecef6a9da7fefd",
            "55aa003110a4ceaa30911ba7617bf543f43a5d498148fefd",
            "55aa00311061d25f08fa6083a3413bda11d230bbd14ffefd",
        ]
        let legacy = try NaveeProtocol.parse(hex("55aa00301100000102030405060708090a0b0c0d0e0fb8fefd"))
        for key in 0..<5 {
            XCTAssertEqual(Hex.encode(try NaveeProtocol.challengeResponse(to: legacy, keyIndex: key)), expected[key])
        }
        let challenge = hex("000102030405060708090a0b0c0d0e0f")
        let typedAes = try NaveeProtocol.parse(notification(0x30, [0, 1] + challenge))
        XCTAssertEqual(Hex.encode(try NaveeProtocol.challengeResponse(to: typedAes, keyIndex: 3)), expected[3])
        // Any nonzero extended method means AES.
        let otherAes = try NaveeProtocol.parse(notification(0x30, [0, 2] + challenge))
        XCTAssertEqual(Hex.encode(try NaveeProtocol.challengeResponse(to: otherAes, keyIndex: 3)), expected[3])
        // Method 0 means XOR with the key.
        let xor = try NaveeProtocol.parse(notification(0x30, [0, 0] + challenge))
        let xorFrame = try NaveeProtocol.challengeResponse(to: xor, keyIndex: 0)
        XCTAssertEqual(xorFrame.count, 24)
        for i in 5..<21 { XCTAssertEqual(xorFrame[i], 0xA0) }
    }

    func testRejectsMalformedAndDangerous() {
        XCTAssertThrowsError(try NaveeProtocol.read(0x50))
        XCTAssertThrowsError(try NaveeProtocol.write(0x50, [1]))   // release is not in the allowlist
        XCTAssertThrowsError(try NaveeProtocol.write(0x51, [2]))
        XCTAssertThrowsError(try NaveeProtocol.write(0x51, []))
        XCTAssertThrowsError(try NaveeProtocol.auth(identity: [UInt8](repeating: 0, count: 5)))
        XCTAssertThrowsError(try NaveeProtocol.auth(identity: [UInt8](repeating: 0, count: 6), keyIndex: 5))
        XCTAssertThrowsError(try NaveeProtocol.auth(identity: [UInt8](repeating: 0, count: 6), role: 2))
        XCTAssertThrowsError(try NaveeProtocol.parse([]))
        XCTAssertThrowsError(try NaveeProtocol.parse(hex("55aa00706ffefd")))  // a read request is not a notification
        // A challenge-free auth OK has nothing to answer.
        let authOk = try! NaveeProtocol.parse(hex("55aa0030010030fefd"))
        XCTAssertThrowsError(try NaveeProtocol.challengeResponse(to: authOk))
    }

    func testParseRetainsStatusAndOffsets() throws {
        let challenge = try NaveeProtocol.parse(hex("55aa00301100000102030405060708090a0b0c0d0e0fb8fefd"))
        XCTAssertEqual(challenge.cmd, 0x30)
        XCTAssertEqual(challenge.status, 0)
        XCTAssertEqual(Hex.encode(challenge.payload), "000102030405060708090a0b0c0d0e0f")
        let lockErr = try NaveeProtocol.parse(notification(0x51, [7]))
        XCTAssertEqual(lockErr.status, 7)
        XCTAssertTrue(lockErr.payload.isEmpty)
    }

    func testDecoderReassembly() throws {
        let challenge = hex("55aa00301100000102030405060708090a0b0c0d0e0fb8fefd")
        // Every split point yields exactly one frame.
        for split in 0...challenge.count {
            var d = NaveeProtocol.Decoder()
            var frames = d.feed(Array(challenge[0..<split]))
            frames += d.feed(Array(challenge[split..<challenge.count]))
            XCTAssertEqual(frames.count, 1, "split \(split)")
            XCTAssertEqual(d.bufferedBytes, 0)
        }
        // Coalesced replies.
        var d = NaveeProtocol.Decoder()
        let authOk = hex("55aa0030010030fefd")
        let car = notification(0x70, [0, 1, 2, 0])
        let frames = d.feed(challenge + authOk + car)
        XCTAssertEqual(frames.count, 3)
        XCTAssertEqual(frames[2].cmd, 0x70)
    }

    func testN65iChecksumStyle() throws {
        let n65i = hex("55aa00300100dbfefd")   // header-free checksum
        let reply = try NaveeProtocol.parse(n65i)
        XCTAssertEqual(reply.checksum, .afterHeader)
        let standard = try NaveeProtocol.parse(hex("55aa0030010030fefd"))
        XCTAssertEqual(standard.checksum, .standard)
        // A connection never mixes styles.
        var d = NaveeProtocol.Decoder()
        XCTAssertEqual(d.feed(n65i).count, 1)
        XCTAssertTrue(d.feed(hex("55aa0030010030fefd")).isEmpty)
    }

    func testHexRoundTrip() {
        XCTAssertEqual(Hex.decode("86:00:12:34:56:78"), Hex.decode("860012345678"))
        XCTAssertNil(Hex.decode("xyz"))
        XCTAssertNil(Hex.decode("ab0"))
    }
}
