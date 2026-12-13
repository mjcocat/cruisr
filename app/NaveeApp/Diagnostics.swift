import Foundation
import MetricKit
import SwiftUI
import UIKit

/// Crash and hang reports from iOS (MetricKit). After Cruisr crashes, freezes, or is stopped for using too much,
/// iOS hands the report over the next time the app opens. We keep the last few on the phone and the rider can
/// send them to the developer (the same collector as the model check) or share the file. Nothing is sent by
/// itself, and the reports hold no location, serials or keys: just what went wrong in the app's code.
final class DiagnosticsStore: NSObject, ObservableObject, MXMetricManagerSubscriber {
    static let shared = DiagnosticsStore()

    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        let received: Date
        /// When the problem happened, as far as iOS says (the payload's window).
        let happened: Date
        let kinds: [String]
        /// One line per problem, e.g. "Crash: EXC_BAD_ACCESS (SIGSEGV)".
        let lines: [String]
        let file: String
        let appVersion: String
        var sentID: String?
    }

    @Published private(set) var entries: [Entry] = []
    var unsentCount: Int { entries.filter { $0.sentID == nil }.count }

    private static let keep = 10
    private let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let f = base.appendingPathComponent("Diagnostics", isDirectory: true)
        try? FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
        return f
    }()
    private var indexURL: URL { folder.appendingPathComponent("index.json") }

    private override init() {
        super.init()
        if let d = try? Data(contentsOf: indexURL), let e = try? JSONDecoder().decode([Entry].self, from: d) {
            entries = e
        }
    }

    /// Call once at launch: subscribe, and pick up anything iOS is still holding from before.
    func start() {
        MXMetricManager.shared.add(self)
        ingest(MXMetricManager.shared.pastDiagnosticPayloads)
    }

    func didReceive(_ payloads: [MXDiagnosticPayload]) { ingest(payloads) }

    func fileURL(_ e: Entry) -> URL { folder.appendingPathComponent(e.file) }

    func markSent(_ ids: [UUID], receipt: String) {
        for i in entries.indices where ids.contains(entries[i].id) { entries[i].sentID = receipt }
        save()
    }

    func deleteAll() {
        for e in entries { try? FileManager.default.removeItem(at: fileURL(e)) }
        entries = []
        save()
    }

    // MARK: Building the report to send

    /// One JSON report for the collector: the app and phone, the rider's note, and each saved payload as iOS
    /// gave it (call stacks are addresses; they're matched to code with the build's dSYM on the Mac).
    func report(for chosen: [Entry], note: String) -> (id: String, data: Data)? {
        let payloads: [Any] = chosen.compactMap { e in
            (try? Data(contentsOf: fileURL(e))).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        }
        guard !payloads.isEmpty else { return nil }
        let id = UUID().uuidString
        let info = Bundle.main.infoDictionary ?? [:]
        let body: [String: Any] = [
            "schema": 1,
            "kind": "diagnostics",
            "reportID": id,
            "app": [
                "version": info["CFBundleShortVersionString"] as? String ?? "?",
                "build": info["CFBundleVersion"] as? String ?? "?",
                "ios": UIDevice.current.systemVersion,
                "device": Self.deviceModel(),
            ],
            "summary": chosen.flatMap(\.lines),
            "notes": note,
            "payloads": payloads,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.prettyPrinted, .sortedKeys])
        else { return nil }
        return (id, data)
    }

    static func deviceModel() -> String {
        var info = utsname(); uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
        }
    }

    // MARK: Storing

    private func ingest(_ payloads: [MXDiagnosticPayload]) {
        guard !payloads.isEmpty else { return }
        let made: [(Entry, Data)] = payloads.compactMap { p in
            let lines = Self.lines(p)
            guard !lines.isEmpty else { return nil }
            let data = p.jsonRepresentation()
            let id = UUID()
            let version = p.crashDiagnostics?.first?.metaData.applicationBuildVersion
                ?? (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?")
            return (Entry(id: id, received: Date(), happened: p.timeStampEnd,
                          kinds: Array(Set(lines.map { String($0.prefix { $0 != ":" }) })).sorted(),
                          lines: lines, file: "\(id.uuidString).json", appVersion: version, sentID: nil), data)
        }
        DispatchQueue.main.async { [self] in
            for (e, data) in made {
                // The same payload can come both from the past list and the callback; skip a repeat.
                if entries.contains(where: { $0.happened == e.happened && $0.lines == e.lines }) { continue }
                try? data.write(to: fileURL(e), options: .atomic)
                entries.insert(e, at: 0)
            }
            entries.sort { $0.happened > $1.happened }
            for old in entries.dropFirst(Self.keep) { try? FileManager.default.removeItem(at: fileURL(old)) }
            entries = Array(entries.prefix(Self.keep))
            save()
        }
    }

    private func save() {
        if let d = try? JSONEncoder().encode(entries) { try? d.write(to: indexURL, options: .atomic) }
    }

    private static func lines(_ p: MXDiagnosticPayload) -> [String] {
        var out: [String] = []
        for c in p.crashDiagnostics ?? [] {
            let what = [c.exceptionType.map { "type \($0)" }, c.signal.map { "signal \($0)" },
                        c.terminationReason].compactMap { $0 }.joined(separator: ", ")
            out.append("Crash: " + (what.isEmpty ? "no details" : what))
        }
        for h in p.hangDiagnostics ?? [] {
            out.append("Freeze: \(Int(h.hangDuration.converted(to: .seconds).value.rounded())) s")
        }
        for c in p.cpuExceptionDiagnostics ?? [] {
            out.append("Too much CPU: \(Int(c.totalCPUTime.converted(to: .seconds).value.rounded())) s")
        }
        for _ in p.diskWriteExceptionDiagnostics ?? [] { out.append("Too many disk writes") }
        if #available(iOS 16.0, *) {
            for l in p.appLaunchDiagnostics ?? [] {
                out.append("Slow launch: \(Int(l.launchDuration.converted(to: .seconds).value.rounded())) s")
            }
        }
        return out
    }
}

/// You → Crash reports: what iOS has reported, and a way to send them.
struct DiagnosticsView: View {
    @ObservedObject private var store = DiagnosticsStore.shared
    @State private var note = ""
    @State private var sending = false
    @State private var result: String?
    @State private var shareFile: URL?

    var body: some View {
        List {
            Section {
                Text("If Cruisr crashes or freezes, iPhone hands a report to the app the next time you open it. Nothing is sent unless you send it here. Reports hold no location, scooter serials or keys.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if store.entries.isEmpty {
                Section { Text("No reports. 🎉").foregroundStyle(.secondary) }
            } else {
                Section("Reports") {
                    ForEach(store.entries) { e in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(e.happened.formatted(date: .abbreviated, time: .shortened)).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text(e.sentID == nil ? "Not sent" : "Sent")
                                    .font(.caption).foregroundStyle(e.sentID == nil ? .orange : .secondary)
                            }
                            ForEach(e.lines, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
                            Text("Build \(e.appVersion)").font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                }
                Section {
                    TextField("What were you doing? (optional)", text: $note, axis: .vertical)
                        .lineLimit(2...5)
                    if ReportUploader.endpoint != nil {
                        Button {
                            Task { await send() }
                        } label: {
                            HStack {
                                Text(store.unsentCount > 0 ? "Send to the developer" : "Send again")
                                if sending { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(sending)
                    }
                    Button("Share the report file") { shareFile = writeShareFile() }
                    if let result { Text(result).font(.footnote).foregroundStyle(.secondary) }
                }
                Section {
                    Button("Delete all reports", role: .destructive) { store.deleteAll(); result = nil }
                }
            }
        }
        .navigationTitle("Crash reports")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: Binding(get: { shareFile.map(ShareItem.init) }, set: { if $0 == nil { shareFile = nil } })) { item in
            ActivitySheet(items: [item.url])
        }
    }

    private var chosen: [DiagnosticsStore.Entry] {
        let unsent = store.entries.filter { $0.sentID == nil }
        return unsent.isEmpty ? store.entries : unsent
    }

    private func send() async {
        let picked = chosen
        guard let built = store.report(for: picked, note: note) else { result = "Couldn't read the reports."; return }
        sending = true; defer { sending = false }
        do {
            let receipt = try await ReportUploader.send(built.data, reportID: built.id)
            store.markSent(picked.map(\.id), receipt: receipt)
            result = "Sent. Reference \(receipt). Thanks!"
            note = ""
        } catch {
            result = (error as? ReportUploader.Failure)?.message ?? "Couldn't send: \(error.localizedDescription)"
        }
    }

    private func writeShareFile() -> URL? {
        guard let built = store.report(for: store.entries, note: note) else { return nil }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Cruisr-diagnostics-\(built.id.prefix(8)).json")
        return (try? built.data.write(to: url, options: .atomic)) == nil ? nil : url
    }

    private struct ShareItem: Identifiable { let url: URL; var id: URL { url } }
}

/// The system share sheet for a file.
private struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
