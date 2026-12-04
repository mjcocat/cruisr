import XCTest
@testable import NaveeCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Made-up replies in the shape the official app receives (no real account data).
final class NaveeAccountTests: XCTestCase {
    func testCaptchaParsing() throws {
        let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3])
        let reply = #"{"code":200,"msg":"成功","data":{"uuid":"abc123","img":"\#(jpeg.base64EncodedString())"}}"#
        let c = try NaveeAccount.parseCaptcha(Data(reply.utf8))
        XCTAssertEqual(c.uuid, "abc123")
        XCTAssertEqual(c.jpeg, jpeg)
        let dataURL = #"{"code":"200","msg":"ok","data":{"uuid":"u","img":"data:image/jpeg;base64,\#(jpeg.base64EncodedString())"}}"#
        XCTAssertEqual(try NaveeAccount.parseCaptcha(Data(dataURL.utf8)).jpeg, jpeg)
    }

    func testLoginGivesOwnerKey() throws {
        let reply = #"{"code":200,"msg":"成功","data":{"userId":12345678,"token":"eyJ.secret.token"}}"#
        XCTAssertEqual(try NaveeAccount.parseUserID(Data(reply.utf8)), 12_345_678)
        // 12345678 = 0x00BC614E → 88 00 00 BC 61 4E (top byte zero gets the 88 marker)
        XCTAssertEqual(try NaveeAccount.ownerKey(fromLogin: Data(reply.utf8)).hex, "880000BC614E")
        let asString = #"{"code":200,"data":{"userId":"12345678"}}"#
        XCTAssertEqual(try NaveeAccount.parseUserID(Data(asString.utf8)), 12_345_678)
    }

    func testServerMessagesAndJunk() {
        let wrong = #"{"code":500,"msg":"Verification code error","data":null}"#
        XCTAssertThrowsError(try NaveeAccount.parseUserID(Data(wrong.utf8))) {
            XCTAssertEqual($0 as? NaveeAccount.Failure, .server("Verification code error"))
        }
        XCTAssertThrowsError(try NaveeAccount.parseUserID(Data("<html>".utf8))) {
            XCTAssertEqual($0 as? NaveeAccount.Failure, .unreadable)
        }
        XCTAssertThrowsError(try NaveeAccount.parseUserID(Data(#"{"code":200,"data":{}}"#.utf8))) {
            XCTAssertEqual($0 as? NaveeAccount.Failure, .noUserID)
        }
    }

    func testLoginRequestShape() throws {
        let c = NaveeAccount.Captcha(uuid: "u-1", jpeg: Data())
        let r = NaveeAccount.loginRequest(email: " me@example.com ", password: "p&ss@1", captcha: c, code: " ab12 ")
        XCTAssertEqual(r.httpMethod, "POST")
        XCTAssertEqual(r.url?.absoluteString, "https://lj.naveetech.com/tundra-api/login")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Type"), "application/json")
        let body = try JSONSerialization.jsonObject(with: r.httpBody!) as! [String: String]
        XCTAssertEqual(body, ["email": "me@example.com", "passwd": "p&ss@1", "uuid": "u-1", "imgCode": "ab12"])
        XCTAssertEqual(NaveeAccount.captchaRequest().url?.absoluteString, "https://lj.naveetech.com/tundra-api/checkCode")
        XCTAssertNil(r.value(forHTTPHeaderField: "Authorization"), "no token before signing in")
    }
}
