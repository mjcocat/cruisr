import Foundation

/// Sends a guided model check report to the developer's collector at niiice.com/cruisr/ (mjcocat/niiice,
/// cruisr-reports/).
///
/// The address and token come from Info.plist (CruisrReportURL, CruisrReportToken). The token only keeps
/// random traffic out; it ships inside every TestFlight build, so the receiver also limits size and rate.
enum ReportUploader {
    struct Failure: Error { let message: String }

    static var endpoint: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "CruisrReportURL") as? String)
            .flatMap { $0.isEmpty ? nil : URL(string: $0) }
    }
    static var token: String { Bundle.main.object(forInfoDictionaryKey: "CruisrReportToken") as? String ?? "" }

    /// Uploads a report and returns the receiver's short ID for it.
    static func send(_ body: Data, reportID: String) async throws -> String {
        guard let url = endpoint, !token.isEmpty else {
            throw Failure(message: "This build has no report address set up. Share the report file instead.")
        }
        var request = URLRequest(url: url.appendingPathComponent("v1/reports"), timeoutInterval: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(reportID, forHTTPHeaderField: "Idempotency-Key")   // a retry doesn't store it twice
        request.httpBody = body

        let (data, response): (Data, URLResponse)
        do { (data, response) = try await URLSession.shared.data(for: request) }
        catch { throw Failure(message: "Couldn't reach the report server. Check your connection and try again.") }

        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            switch code {
            case 413: throw Failure(message: "The report is too large to send. Share the report file instead.")
            case 429: throw Failure(message: "Too many reports from here just now. Try again in a few minutes.")
            default: throw Failure(message: "The report server answered \(code). Try again later.")
            }
        }
        struct Reply: Decodable { let id: String }
        return (try? JSONDecoder().decode(Reply.self, from: data))?.id ?? String(reportID.prefix(8))
    }
}
