import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One-time lookup of the owner key through the person's own NAVEE account, as the official app signs in:
///  1. GET  /tundra-api/checkCode → { data: { uuid, img } }   a JPEG image code (captcha), base64
///  2. POST /tundra-api/login     { email, passwd, uuid, imgCode } → { data: { userId, token } }
/// The user ID becomes the owner key (OwnerKey.fromUserID). Cruisr keeps neither the password nor the token,
/// and calls nothing else. Documented from the official iOS app 2.2.0's traffic (Dec 2026); the password goes as
/// typed, over HTTPS. Accounts that sign in with Apple, Google or Facebook have no password to send here.
public enum NaveeAccount {
    public static let base = URL(string: "https://lj.naveetech.com/tundra-api/")!

    public struct Captcha: Equatable {
        public let uuid: String
        public let jpeg: Data
    }

    public enum Failure: Error, Equatable {
        case server(String)          // NAVEE's own message, e.g. wrong code or password
        case unreadable
        case noUserID
        public var message: String {
            switch self {
            case .server(let m): return m
            case .unreadable: return "NAVEE's server sent an answer Cruisr doesn't understand."
            case .noUserID: return "Signed in, but NAVEE didn't send a user ID."
            }
        }
    }

    private static func request(_ path: String, method: String, language: String) -> URLRequest {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = method
        r.timeoutInterval = 20
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("iOS", forHTTPHeaderField: "platform")
        r.setValue("master", forHTTPHeaderField: "area")
        r.setValue(language, forHTTPHeaderField: "language")
        r.setValue("Cruisr (community app for NAVEE scooters)", forHTTPHeaderField: "User-Agent")
        return r
    }

    public static func captchaRequest(language: String = "en") -> URLRequest {
        request("checkCode", method: "GET", language: language)
    }

    public static func loginRequest(email: String, password: String, captcha: Captcha, code: String,
                                    language: String = "en") -> URLRequest {
        var r = request("login", method: "POST", language: language)
        let body: [String: String] = ["email": email.trimmingCharacters(in: .whitespacesAndNewlines),
                                      "passwd": password,
                                      "uuid": captcha.uuid,
                                      "imgCode": code.trimmingCharacters(in: .whitespacesAndNewlines)]
        r.httpBody = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        return r
    }

    /// The `data` object of a successful reply, or NAVEE's message. Success is code 200 (as number or string).
    private static func payload(_ data: Data) throws -> [String: Any] {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw Failure.unreadable }
        let code = (obj["code"] as? Int) ?? Int(obj["code"] as? String ?? "")
        guard code == 200 else {
            let msg = (obj["msg"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "NAVEE refused the sign-in."
            throw Failure.server(msg)
        }
        guard let d = obj["data"] as? [String: Any] else { throw Failure.unreadable }
        return d
    }

    public static func parseCaptcha(_ data: Data) throws -> Captcha {
        let d = try payload(data)
        guard let uuid = d["uuid"] as? String, var img = d["img"] as? String else { throw Failure.unreadable }
        if let comma = img.firstIndex(of: ","), img.hasPrefix("data:") { img = String(img[img.index(after: comma)...]) }
        guard let jpeg = Data(base64Encoded: img, options: .ignoreUnknownCharacters) else { throw Failure.unreadable }
        return Captcha(uuid: uuid, jpeg: jpeg)
    }

    /// The account's user ID from the login reply. The token in the same reply is ignored.
    public static func parseUserID(_ data: Data) throws -> UInt64 {
        let d = try payload(data)
        if let n = d["userId"] as? NSNumber { return n.uint64Value }
        if let s = d["userId"] as? String, let n = UInt64(s) { return n }
        throw Failure.noUserID
    }

    /// The owner key for a login reply.
    public static func ownerKey(fromLogin data: Data) throws -> OwnerKey {
        guard let key = OwnerKey.fromUserID(try parseUserID(data)) else { throw Failure.noUserID }
        return key
    }
}
