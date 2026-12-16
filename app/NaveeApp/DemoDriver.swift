import Foundation
import SwiftUI
import NaveeCore

/// Drives the app against the in-memory FakeScooter so the whole UI works with no hardware. Runs entirely on
/// the main thread on a 1 s timer: advances the simulation, polls, and injects a ride frame for live speed.
/// It can present itself as any model in ModelCatalog, so the controls Cruisr offers each model can be seen
/// (the session applies that model's rules, exactly as it would on a real scooter).
final class DemoDriver: SessionDelegate {
    static let identity: [UInt8] = [0x88, 0x6B, 0x33, 0xAF, 0x01, 0xC2]
    static let defaultModelID = 25382   // the UT5 MAX, unless the person picked another model

    /// The model the demo last ran as (the person's pick), or the UT5 MAX.
    static var savedModelID: Int {
        get {
            let id = UserDefaults.standard.integer(forKey: "demo.modelID")
            return ModelCatalog.model(for: id) == nil ? defaultModelID : id
        }
        set { UserDefaults.standard.set(newValue, forKey: "demo.modelID") }
    }

    let modelID: Int

    let scooter = FakeScooter(ownerIdentity: identity)
    private let loop: LoopbackTransport
    private let session: Session
    private var timer: Timer?

    var onState: ((SessionState) -> Void)?
    var onReadings: ((Readings) -> Void)?
    var onChange: ((ChangeOutcome) -> Void)?
    var onPin: (([Int]?) -> Void)?

    init(modelID: Int = DemoDriver.defaultModelID) {
        self.modelID = modelID
        scooter.accelerationAtByte1 = ModelCatalog.settingsByteIsNotDriveMode(modelID)
        loop = LoopbackTransport(scooter: scooter)
        session = Session(transport: loop, key: OwnerKey(bytes: Self.identity), modelID: modelID)
        loop.session = session
        session.delegate = self
    }

    func start() {
        session.start(); loop.pump()
        let t = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        tick()
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func tick() {
        scooter.tick(seconds: 1)
        session.poll(); loop.pump()
        session.receive(scooter.rideFrame())   // live speed/trip
    }

    /// Goes through the same gate as a real scooter; returns why it wasn't sent, if it wasn't.
    func setLocked(_ locked: Bool) -> ChangeRefusal? { defer { loop.pump() }; return session.setLocked(locked) }
    func apply(_ setting: ScooterSetting, value: Int) -> ChangeRefusal? { defer { loop.pump() }; return session.change(setting, to: value) }
    func setPin(_ digits: [Int]) -> ChangeRefusal? { defer { loop.pump() }; return session.setPin(digits) }
    func clearPin() -> ChangeRefusal? { defer { loop.pump() }; return session.clearPin() }
    func setChargeStart(unixSeconds: Int64, tzOffsetSeconds: Int) -> ChangeRefusal? {
        defer { loop.pump() }
        return session.setChargeStart(unixSeconds: unixSeconds, tzOffsetSeconds: tzOffsetSeconds,
                                      nowUnixSeconds: Int64(Date().timeIntervalSince1970))
    }
    func revealPin() { session.revealPin(); loop.pump() }
    func release() -> ChangeRefusal? { defer { loop.pump() }; return session.release() }

    // Demo-only toggles exposed in the UI.
    var isRiding: Bool { scooter.demo.riding }
    var isCharging: Bool { scooter.demo.charging }
    func setRiding(_ on: Bool) { scooter.demo.riding = on; if on { scooter.demo.charging = false } }
    func setCharging(_ on: Bool) { scooter.demo.charging = on; if on { scooter.demo.riding = false } }

    func session(_ session: Session, didChangeState state: SessionState) { onState?(state) }
    func session(_ session: Session, didUpdate readings: Readings) { onReadings?(readings) }
    func session(_ session: Session, didFinish change: ChangeOutcome) { onChange?(change) }
    func session(_ session: Session, didRevealPin digits: [Int]?) { onPin?(digits) }
}

/// Every model Cruisr knows, for the demo: pick one to see the controls the app offers it. Names NAVEE uses for
/// more than one model ID get the ID beside them, since their controls can differ.
struct DemoModelPicker: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private struct Entry: Identifiable {
        let id: Int
        let name: String
        let controls: Int
        let experimental: Int
        let pin: Bool
    }

    private var entries: [Entry] {
        let models = ModelCatalog.allModels
        let names = Dictionary(grouping: models, by: \.name)
        return models.map { m in
            let offered = SettingsCatalog.forModel(m.id).count
            let all = SettingsCatalog.forModel(m.id, includeExperimental: true).count
            let name = (names[m.name]?.count ?? 0) > 1 ? "\(m.name) (\(m.id))" : m.name
            return Entry(id: m.id, name: name, controls: offered, experimental: all - offered,
                         pin: SettingsCatalog.offersPin(m.id))
        }
        .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List(entries) { e in
                Button {
                    vm.switchDemoModel(to: e.id)
                    dismiss()
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.name).foregroundStyle(Theme.text)
                            Text(summary(e)).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        if e.id == vm.advertisedID {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
            }
            .searchable(text: $search, prompt: "Search models")
            .navigationTitle("Demo model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func summary(_ e: Entry) -> String {
        var parts = [e.controls == 1 ? String(localized: "1 control") : String(localized: "\(e.controls) controls")]
        if e.experimental > 0 { parts.append(String(localized: "\(e.experimental) experimental")) }
        if e.pin { parts.append(String(localized: "PIN")) }
        return parts.joined(separator: " · ")
    }
}
