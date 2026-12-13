import SwiftUI
import UIKit

/// You → Contact us: a message to the developer. It goes through the same collector as the model check and crash
/// reports, which emails it on (with Reply-To set to the rider's email, if they give one). Builds without the
/// collector set up fall back to opening Mail.
struct ContactView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.openURL) private var openURL
    @State private var message = ""
    @AppStorage("contact.email") private var email = ""
    @State private var sending = false
    @State private var result: String?
    @State private var sent = false
    @FocusState private var focused: Bool

    static let address = "cruisr@niiice.com"

    private var trimmed: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var emailOK: Bool {
        let e = email.trimmingCharacters(in: .whitespaces)
        return e.isEmpty || (e.contains("@") && e.contains(".") && !e.contains(" "))
    }

    var body: some View {
        Form {
            if sent {
                Section {
                    Label("Sent. Thanks for writing!", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Theme.ok)
                    if !email.isEmpty {
                        Text("Replies go to \(email).").font(.footnote).foregroundStyle(.secondary)
                    }
                    Button("Write another") { sent = false; result = nil }
                }
            } else {
                Section {
                    TextField("Questions, ideas, something not working…", text: $message, axis: .vertical)
                        .lineLimit(6...16)
                        .focused($focused)
                } header: {
                    Text("Message")
                }
                Section {
                    TextField("you@example.com", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Your email (optional)")
                } footer: {
                    Text(emailOK ? "Only if you'd like a reply. Your message also includes the Cruisr version, iPhone model and, if one is connected, your scooter's model. Nothing else."
                                 : "That doesn't look like an email address.")
                }
                Section {
                    Button {
                        Task { await send() }
                    } label: {
                        HStack {
                            Text("Send").fontWeight(.semibold)
                            if sending { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(trimmed.isEmpty || !emailOK || sending)
                    if let result { Text(result).font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    Button("Email \(Self.address) instead") { openMail() }
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Contact us")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if message.isEmpty { focused = true } }
    }

    private var appInfo: [String: String] {
        let info = Bundle.main.infoDictionary ?? [:]
        return [
            "version": info["CFBundleShortVersionString"] as? String ?? "?",
            "build": info["CFBundleVersion"] as? String ?? "?",
            "ios": UIDevice.current.systemVersion,
            "device": DiagnosticsStore.deviceModel(),
        ]
    }

    private func send() async {
        guard ReportUploader.endpoint != nil else { openMail(); return }
        let id = UUID().uuidString
        var body: [String: Any] = [
            "schema": 1, "kind": "contact", "reportID": id,
            "message": String(trimmed.prefix(10_000)),
            "contact": email.trimmingCharacters(in: .whitespaces),
            "app": appInfo,
        ]
        if vm.isReady, !vm.isDemo { body["scooter"] = vm.modelName }
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return }
        sending = true; defer { sending = false }
        do {
            _ = try await ReportUploader.send(data, reportID: id)
            message = ""; result = nil; sent = true
        } catch {
            result = ((error as? ReportUploader.Failure)?.message ?? "Couldn't send.")
                + " " + String(localized: "You can email us instead (below).")
        }
    }

    private func openMail() {
        let a = appInfo
        let text = trimmed + "\n\n—\nCruisr \(a["version"] ?? "") (\(a["build"] ?? "")), \(a["device"] ?? ""), iOS \(a["ios"] ?? "")"
        var c = URLComponents()
        c.scheme = "mailto"; c.path = Self.address
        c.queryItems = [URLQueryItem(name: "subject", value: "Cruisr"), URLQueryItem(name: "body", value: text)]
        if let url = c.url { openURL(url) }
    }
}
