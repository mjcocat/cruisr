import SwiftUI
import UIKit
import NaveeCore

/// Shown in TestFlight (and Debug) builds only: the guided model check is for beta testers.
enum TestFlightBuild {
    static let isActive: Bool = {
        #if DEBUG
        return true
        #else
        return Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
        #endif
    }()
}

/// A guided, five-minute check a beta tester runs on their own scooter. It records what the scooter reports at
/// each step (secrets dropped as it records, see NaveeCore.ModelCheck), asks a few yes/no questions, and sends
/// the result to the developer so support for that model can be checked or fixed.
struct ModelCheckView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss

    private enum Step: Int, CaseIterable { case intro, model, parked, modes, lights, ride, controls, send, done }
    @State private var step: Step = .intro
    @State private var report: ModelCheck.Report?
    @State private var startMs: Int64 = 0

    // Model
    @State private var pickedModel = ""
    @State private var typedModel = ""
    // Parked
    @State private var waiting = 0
    /// nil before reading, "unanswered" while asking, then the tester's answer.
    @State private var batteryAnswer: String?
    @State private var displayBattery = ""
    // Modes
    @State private var otherMode = ""
    // Lights
    @State private var lightDone: Set<String> = []
    // Ride
    @State private var riding = false
    @State private var topSeen: Double = 0
    @State private var displayTop = ""
    // Controls
    @State private var controlsRunning = false
    @State private var controlLines: [String] = []
    // Send
    @State private var notes = ""
    @State private var contact = ""
    @State private var sending = false
    @State private var sendError: String?
    @State private var receipt: String?
    @State private var exportURL: URL?

    private var modelID: Int { vm.advertisedID }
    private var stepCount: Int { Step.send.rawValue }

    var body: some View {
        VStack(spacing: 0) {
            if step != .intro && step != .done {
                ProgressView(value: Double(step.rawValue), total: Double(stepCount))
                    .tint(Theme.accent).padding(.horizontal).padding(.top, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) { content }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !vm.isReady && step != .intro && step != .send && step != .done {
                Label("Scooter disconnected. Keep it on and close by; Cruisr reconnects by itself.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(Theme.orange).padding()
            }
        }
        .navigationTitle("Model check")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { if step != .done { _ = vm.stopFrameCapture() } }
        .onChange(of: vm.readings.speedKmh) { _, v in if riding, let v { topSeen = max(topSeen, v) } }
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .intro: intro
        case .model: modelStep
        case .parked: parkedStep
        case .modes: modesStep
        case .lights: lightsStep
        case .ride: rideStep
        case .controls: controlsStep
        case .send: sendStep
        case .done: doneStep
        }
    }

    // MARK: Steps

    private var intro: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checklist").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text("Help Cruisr support your scooter").font(.title2.bold())
            Text("This takes about five minutes. Cruisr walks you through a few simple things on your scooter and records what the scooter reports, so the developer can check that everything shows and works correctly on your model.")
            VStack(alignment: .leading, spacing: 8) {
                Label("Readings like battery, speed and drive mode", systemImage: "checkmark.circle")
                Label("Firmware versions and your region (e.g. US)", systemImage: "checkmark.circle")
                Label("Your answers and any notes you add", systemImage: "checkmark.circle")
            }.foregroundStyle(Theme.text)
            VStack(alignment: .leading, spacing: 8) {
                Label("Never your owner key, serial number, PIN or location", systemImage: "lock.fill")
                Label("Nothing is sent until you tap Send at the end", systemImage: "hand.raised.fill")
            }.foregroundStyle(Theme.muted)
            Text("You'll need: your scooter switched on and parked, about 2 minutes of space to ride slowly (optional).")
                .font(.footnote).foregroundStyle(Theme.muted)
            primary("Start") { begin() }.disabled(!vm.isReady)
            if !vm.isReady { Text("Connect to your scooter first.").font(.footnote).foregroundStyle(Theme.orange) }
        }
    }

    private var modelStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(1, "Which scooter is this?", "Check the model name on the scooter's deck or box.")
            Picker("Model", selection: $pickedModel) {
                ForEach(ModelCatalog.allNames, id: \.self) { Text($0).tag($0) }
                Text("Something else").tag("")
            }
            .pickerStyle(.wheel)
            if pickedModel.isEmpty {
                TextField("Type the model name", text: $typedModel)
                    .textFieldStyle(.roundedBorder).textInputAutocapitalization(.characters)
            }
            primary("Next") {
                report?.testerModel = pickedModel.isEmpty ? typedModel.trimmingCharacters(in: .whitespaces) : pickedModel
                go(.parked)
            }.disabled(pickedModel.isEmpty && typedModel.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var parkedStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(2, "Park it and unlock it", "Leave the scooter switched on, standing still and unlocked, with your phone next to it.")
            checklistRow("Scooter is on", vm.isReady)
            checklistRow("Standing still", (vm.readings.speedKmh ?? 0) < 0.5)
            checklistRow("Unlocked", vm.readings.locked == false)
            if vm.readings.locked == true {
                Button("Unlock it from Cruisr") { vm.setLocked(false) }.buttonStyle(.bordered)
            }
            if batteryAnswer == nil {
                if waiting > 0 {
                    HStack { ProgressView(); Text("Reading the scooter… \(waiting)s") }
                } else {
                    primary("It's parked and unlocked") { readParked() }
                        .disabled(!vm.isReady || vm.readings.locked != false)
                }
            } else {
                if let pct = vm.readings.batteryPercent {
                    Text("Cruisr reads **\(pct)%** battery. Does the scooter's display show the same?")
                } else {
                    Text("Cruisr couldn't read the battery level. What does the scooter's display show?")
                }
                HStack {
                    if vm.readings.batteryPercent != nil {
                        choice("Yes, same", batteryAnswer == "same") { batteryAnswer = "same" }
                    }
                    choice("Different", batteryAnswer == "different") { batteryAnswer = "different" }
                    choice("Display has no %", batteryAnswer == "no display") { batteryAnswer = "no display" }
                }
                if batteryAnswer == "different" {
                    TextField("What the display shows, e.g. 74%", text: $displayBattery).textFieldStyle(.roundedBorder)
                }
                primary("Next") {
                    answer("Battery % matches the display", batteryAnswer! + (displayBattery.isEmpty ? "" : " (display: \(displayBattery))"))
                    go(.modes)
                }.disabled(batteryAnswer == "unanswered")
            }
        }
    }

    private var modesStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(3, "Drive modes", "Press the mode button on your scooter. Each time the display changes mode, tap the matching mode here.")
            HStack {
                Text("Cruisr sees:").foregroundStyle(Theme.muted)
                Text(vm.readings.drivingModeRaw.map { DriveMode.label(productID: ModelCatalog.driveModeProduct(for: modelID), code: $0) } ?? "—")
                    .font(.headline.monospaced())
            }
            ForEach(ModelCheck.modesToPress, id: \.self) { mode in
                let done = report?.modes.contains { $0.mode == mode } == true
                Button { recordMode(mode) } label: {
                    HStack { Text("My display shows \(mode)"); Spacer(); if done { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) } }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.bordered).controlSize(.large)
            }
            HStack {
                TextField("Another mode (e.g. Eco, Turbo)", text: $otherMode).textFieldStyle(.roundedBorder)
                Button("Add") { recordMode(otherMode.trimmingCharacters(in: .whitespaces)); otherMode = "" }
                    .disabled(otherMode.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            Text("Skip any mode your scooter doesn't have.").font(.footnote).foregroundStyle(Theme.muted)
            primary("Done with modes") { go(.lights) }.disabled(report?.modes.isEmpty != false)
            Button("My scooter has no mode button") { answer("Drive modes", "no mode button"); go(.lights) }
                .font(.footnote)
        }
    }

    private var lightsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(4, "Lights", "Use the scooter's own button (not Cruisr) for these.")
            stepButton("Turn the headlight ON, then tap here", key: "light on")
            stepButton("Now turn the headlight OFF, then tap here", key: "light off").disabled(!lightDone.contains("light on"))
            primary("Next") { go(.ride) }.disabled(lightDone.count < 2)
            Button("Skip: I can't switch the light myself") { answer("Lights", "skipped"); go(.ride) }.font(.footnote)
        }
    }

    private var rideStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(5, "A short, slow ride (optional)", "This checks speed and power readings.")
            if !riding && report?.snapshots.contains(where: { $0.step == "ride end" }) != true {
                Label("Put your phone in your pocket. Don't look at it while riding.", systemImage: "iphone.slash")
                    .foregroundStyle(Theme.orange)
                Text("Ride slowly for about 30 seconds somewhere safe and open, then stop, park and take your phone out again. Cruisr records on its own.")
                primary("Start the ride test") { riding = true; topSeen = 0; snap("ride start") }
                Button("Skip the ride test") { answer("Ride test", "skipped"); go(controlsAvailable ? .controls : .send) }
                    .font(.footnote)
            } else if riding {
                HStack { ProgressView(); Text("Recording… ride now, tap below once you've stopped.") }
                primary("I've stopped") { riding = false; snap("ride end") }
                    .disabled((vm.readings.speedKmh ?? 0) > 0.5)
            } else {
                Text("Cruisr's highest speed: **\(speedText(topSeen))**")
                TextField("Highest speed your display showed (optional)", text: $displayTop).textFieldStyle(.roundedBorder)
                primary("Next") {
                    answer("Ride top speed", "Cruisr \(String(format: "%.1f", topSeen)) km/h; display: \(displayTop.isEmpty ? "not given" : displayTop)")
                    go(controlsAvailable ? .controls : .send)
                }
            }
        }
    }

    private var controlsAvailable: Bool { !ModelCheck.controlsToTry(modelID: modelID).isEmpty }

    private var controlsStep: some View {
        let list = ModelCheck.controlsToTry(modelID: modelID)
        return VStack(alignment: .leading, spacing: 16) {
            header(6, "Try a few settings (optional)", "Cruisr switches each of these once and straight back, so nothing changes in the end. Nothing here affects how the scooter rides.")
            ForEach(list, id: \.key) { s in Label(s.label, systemImage: "switch.2") }
            Text("Keep the scooter parked and unlocked.").font(.footnote).foregroundStyle(Theme.muted)
            ForEach(controlLines, id: \.self) { Text($0).font(.footnote.monospaced()) }
            if controlsRunning {
                HStack { ProgressView(); Text("Trying settings…") }
            } else if (report?.controls.isEmpty ?? true) {
                primary("Try them") { Task { await runControls(list) } }.disabled(!vm.isReady)
                Button("Skip") { answer("Settings test", "skipped"); go(.send) }.font(.footnote)
            } else {
                primary("Next") { go(.send) }
            }
        }
    }

    private var sendStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header(7, "Send your results", "Anything look wrong or missing? Tell us here.")
            TextEditor(text: $notes)
                .frame(minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.outline))
            TextField("Email, if you're happy to be contacted (optional)", text: $contact)
                .textFieldStyle(.roundedBorder).keyboardType(.emailAddress).textInputAutocapitalization(.never)
            if let r = report {
                Text("Sending: \(r.snapshots.count) readings snapshots, \(r.modes.count) drive modes, \(r.controls.count) settings tries and \(r.frames.count) Bluetooth messages (owner key, serial and PIN removed).")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            if let sendError {
                Label(sendError, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger).font(.footnote)
                if let exportURL {
                    ShareLink(item: exportURL) { Label("Share the report file instead", systemImage: "square.and.arrow.up") }
                }
            }
            if sending { HStack { ProgressView(); Text("Sending…") } }
            else { primary(sendError == nil ? "Send" : "Try again") { Task { await send() } } }
        }
        .onAppear(perform: finishCapture)
    }

    private var doneStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 48)).foregroundStyle(Theme.ok)
            Text("Thank you!").font(.title2.bold())
            Text("Your results were sent. If something needs fixing for your model, it'll show up in a coming TestFlight build.")
            if let receipt { Text("Report ID: \(receipt)").font(.footnote.monospaced()).textSelection(.enabled) }
            primary("Close") { dismiss() }
        }
    }

    // MARK: Actions

    private func begin() {
        startMs = Session.monotonicMillis()
        vm.startFrameCapture()
        let info = Bundle.main.infoDictionary ?? [:]
        let app: [String: String] = [
            "version": info["CFBundleShortVersionString"] as? String ?? "?",
            "build": info["CFBundleVersion"] as? String ?? "?",
            "ios": UIDevice.current.systemVersion,
            "device": Self.deviceModel(),
        ]
        report = ModelCheck.Report(reportID: UUID().uuidString, createdAt: ISO8601DateFormatter().string(from: Date()),
                                   app: app, advertisedID: modelID, testerModel: "", readings: vm.readings)
        let guess = ModelCatalog.model(for: modelID)?.name ?? ""
        pickedModel = ModelCatalog.allNames.contains(guess) ? guess : ""
        snap("start")
        go(.model)
    }

    private func go(_ s: Step) { withAnimation { step = s } }

    private func now() -> Int64 { Session.monotonicMillis() - startMs }

    private func snap(_ label: String) {
        report?.snapshots.append(ModelCheck.snapshot(vm.readings, step: label, t: now()))
    }

    private func answer(_ q: String, _ a: String) {
        report?.answers.removeAll { $0.question == q }
        report?.answers.append(.init(question: q, answer: a))
    }

    /// Gives the scooter ten seconds of polling to report everything it reports while parked.
    private func readParked() {
        waiting = 10
        Task { @MainActor in
            while waiting > 0 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waiting -= 1
            }
            snap("parked")
            batteryAnswer = "unanswered"   // now ask the question
        }
    }

    private func recordMode(_ mode: String) {
        guard !mode.isEmpty else { return }
        let raw = vm.readings.drivingModeRaw
        let shown = raw.map { DriveMode.label(productID: ModelCatalog.driveModeProduct(for: modelID), code: $0) } ?? "—"
        report?.modes.removeAll { $0.mode == mode }
        report?.modes.append(.init(mode: mode, raw: raw, shownAs: shown))
        snap("mode \(mode)")
    }

    private func stepButton(_ title: String, key: String) -> some View {
        Button {
            snap(key); lightDone.insert(key)
        } label: {
            HStack {
                Text(title); Spacer()
                if lightDone.contains(key) { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.ok) }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.bordered).controlSize(.large)
    }

    /// Flips each control and flips it back, waiting for the scooter's answer each time.
    @MainActor private func runControls(_ list: [ScooterSetting]) async {
        controlsRunning = true
        defer { controlsRunning = false }
        for s in list {
            guard vm.isReady else { controlLines.append("\(s.label): skipped, not connected"); continue }
            let from = vm.currentValue(s)
            let to = (from ?? 0) == 0 ? 1 : 0
            let outcome = await change(s, to: to)
            var restored = "not needed"
            if outcome == "confirmed" || outcome == "acknowledged" {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                restored = await change(s, to: from ?? (1 - to))
            }
            report?.controls.append(.init(key: s.key, from: from, to: to, outcome: outcome, restored: restored))
            controlLines.append("\(s.label): \(outcome), restored: \(restored)")
            snap("after \(s.key)")
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
    }

    @MainActor private func change(_ s: ScooterSetting, to value: Int) async -> String {
        let before = vm.lastChangeResult?.id
        vm.apply(s, value: value)
        for _ in 0..<40 {   // up to 8 s
            try? await Task.sleep(nanoseconds: 200_000_000)
            if let r = vm.lastChangeResult, r.id != before { return r.outcome }
        }
        return "no answer"
    }

    private func finishCapture() {
        guard let cap = vm.stopFrameCapture() else { return }
        report?.frames = cap.entries
        report?.framesDropped = cap.dropped
        snap("end")
    }

    @MainActor private func send() async {
        guard var r = report else { return }
        r.notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        r.contact = contact.trimmingCharacters(in: .whitespacesAndNewlines)
        report = r
        sending = true; sendError = nil
        defer { sending = false }
        do {
            let data = try r.json()
            receipt = try await ReportUploader.send(data, reportID: r.reportID)
            go(.done)
        } catch {
            sendError = (error as? ReportUploader.Failure)?.message ?? "Couldn't send: \(error.localizedDescription)"
            if let data = try? r.json() {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("cruisr-model-check-\(r.reportID.prefix(8)).json")
                try? data.write(to: url)
                exportURL = url
            }
        }
    }

    // MARK: Pieces

    private func header(_ n: Int, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Step \(n) of \(stepCount)").font(.caption).foregroundStyle(Theme.accentText)
            Text(title).font(.title3.bold())
            Text(detail).foregroundStyle(Theme.muted)
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).frame(maxWidth: .infinity) }
            .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.large)
    }

    private func choice(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Text(title).font(.subheadline) }
            .buttonStyle(.bordered).tint(on ? Theme.accent : Theme.muted)
    }

    private func checklistRow(_ title: String, _ ok: Bool) -> some View {
        Label(title, systemImage: ok ? "checkmark.circle.fill" : "circle")
            .foregroundStyle(ok ? Theme.ok : Theme.muted)
    }

    private func speedText(_ kmh: Double) -> String {
        vm.useMetric ? String(format: "%.1f km/h", kmh) : String(format: "%.1f mph", kmh * 0.621371)
    }

    private static func deviceModel() -> String {
        var info = utsname(); uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { byte in byte != 0 }, as: UTF8.self)
        }
    }
}
