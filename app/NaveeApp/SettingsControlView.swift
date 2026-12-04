import SwiftUI
import NaveeCore

/// Model-specific settings, grouped, following Volt's per-model rules. Each change goes through the session's
/// gate (fresh status, stopped, and per control unlocked or firmware read) and is confirmed by reading it back.
/// Controls not yet confirmed on this model's hardware are flagged with a flask.
struct SettingsControlView: View {
    @EnvironmentObject var vm: ScooterViewModel

    var body: some View {
        List {
            Section {
                Label("A flask marks a control the official app sends for this model but no one has confirmed on "
                      + "one yet. Try those one at a time with the scooter stopped. Changes are only sent when "
                      + "the scooter has just reported it's stopped.", systemImage: "flask")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(vm.settingsGroups, id: \.0) { group, settings in
                Section {
                    ForEach(settings, id: \.key) { setting in
                        SettingRow(setting: setting)
                    }
                } header: {
                    Text(group.rawValue)
                } footer: {
                    footer(for: group)
                }
            }
            Section("About this scooter") {
                LabeledContent("Model", value: vm.modelName)
                if let s = vm.readings.serial { LabeledContent("Serial", value: s) }
                LabeledContent("Dashboard firmware", value: vm.readings.meterVersion ?? "—")
                LabeledContent("Controller firmware", value: vm.readings.controllerVersion ?? "—")
                LabeledContent("Battery firmware", value: vm.readings.batteryVersion ?? "—")
            }
            Section {
                Toggle("Show experimental controls", isOn: $vm.showExperimental)
            } footer: {
                Text("Controls the official NAVEE app hides on this model, which Volt offers only as experiments.")
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private func footer(for group: ScooterSetting.Group) -> some View {
        switch group {
        case .security:
            Text("Proximity unlock needs a handlebar PIN turned on first. The scooter may restart its Bluetooth "
                 + "right after you change it; Cruisr reconnects and confirms. Stay on while locked is how long a "
                 + "locked scooter keeps running before it switches itself off, which also ends Cruisr's connection.")
        case .ride:
            Text("Start speed is how fast you have to kick off before the motor engages. 0 starts from a standstill. "
                 + "Some controls aren't reported back by every scooter; those show the value Cruisr last sent.")
        case .lightsSound:
            Text("The ambient light only shows while the headlight is on (turn it on at the scooter, or use "
                 + "Auto-sensing headlight in the dark).")
        case .preferences:
            Text("Display units also set how Cruisr shows speeds and distances, so the app always matches the dash.")
        default:
            EmptyView()
        }
    }
}

private struct SettingRow: View {
    @EnvironmentObject var vm: ScooterViewModel
    let setting: ScooterSetting

    private var current: Int? { vm.currentValue(setting) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            if vm.lastChangeKey == setting.key, let m = vm.changeMessage {
                Text(m).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var control: some View {
        switch setting.kind(for: vm.advertisedID) {
        case .toggle:
            Toggle(isOn: Binding(
                get: { (current ?? 0) == 1 },
                set: { vm.apply(setting, value: $0 ? 1 : 0) }
            )) { label }

        case .choice(let options):
            Picker(selection: Binding(
                get: { current ?? options.first?.value ?? 0 },
                set: { vm.apply(setting, value: $0) }
            )) {
                ForEach(options, id: \.value) { Text($0.label).tag($0.value) }
            } label: { label }

        case .speedCap(let lo, let hi):
            // Slider position lo-1 means "off" (sent as 0).
            SendOnReleaseSlider(
                current: current.map { $0 == 0 ? lo - 1 : $0 },
                range: (lo - 1)...hi,
                readout: { capReadout($0 < lo ? 0 : $0) },
                send: { vm.apply(setting, value: $0 < lo ? 0 : $0) },
                label: { label })

        case .level(let lo, let hi):
            SendOnReleaseSlider(
                current: current,
                range: lo...hi,
                readout: levelReadout,
                send: { vm.apply(setting, value: $0) },
                label: { label })

        case .ambient:
            AmbientLightControl(current: current, style: vm.readings.ambientStyleRaw,
                                send: { vm.apply(setting, value: $0) }, label: { label })
        }
    }

    /// Speed caps are km/h on the wire; when the scooter is set to miles we show the mph equivalent too,
    /// but never change the value we send.
    private func capReadout(_ v: Int) -> String {
        guard v != 0 else { return "Off" }
        if vm.useMetric { return "\(v) km/h" }
        return "\(Int(Units.speedValue(Double(v), metric: false).rounded())) mph (\(v) km/h)"
    }

    /// Start speed steps are 1 km/h; the official app labels them 0.6 mph apiece (0, 0.6 … 3 mph), so we match.
    private func levelReadout(_ v: Int) -> String {
        if vm.useMetric { return "\(v) km/h" }
        return String(format: "%.1f mph", Double(v) * 0.6)
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(setting.label)
            switch setting.evidence(for: vm.advertisedID) {
            case .official?:
                Image(systemName: "flask").font(.caption2).foregroundStyle(.orange)
            case .experimental?:
                Text("Experimental").font(.caption2).foregroundStyle(.orange)
            default:
                EmptyView()
            }
        }
    }
}

/// A slider that moves freely while dragged and sends one change when released. It then shows the value it
/// sent until the scooter reports a new value back, or for a few seconds if it never does (the row's message
/// says why). Binding straight to the scooter's readback made the thumb snap back on every tick.
private struct SendOnReleaseSlider<Label: View>: View {
    let current: Int?
    let range: ClosedRange<Int>
    let readout: (Int) -> String
    let send: (Int) -> Void
    @ViewBuilder let label: () -> Label

    @State var draft: Double?
    @State var dragging = false
    @State var revert: Task<Void, Never>?

    private var shown: Int { Int((draft ?? Double(current ?? range.lowerBound)).rounded()) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                label()
                Spacer()
                Text(current == nil && draft == nil ? "Not reported" : readout(shown)).foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(get: { draft ?? Double(current ?? range.lowerBound) }, set: { draft = $0 }),
                in: Double(range.lowerBound)...Double(range.upperBound), step: 1,
                onEditingChanged: { editing in
                    dragging = editing
                    guard !editing, let d = draft else { return }
                    let value = Int(d.rounded())
                    if value == current { draft = nil; return }
                    send(value)
                    revert?.cancel()
                    revert = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 6_000_000_000)
                        if !dragging { draft = nil }
                    }
                }
            )
            // No readback (the scooter doesn't report this one): still usable. The thumb starts at the bottom
            // ("off" for a speed cap) and then shows what was sent.
        }
        .onChange(of: current) { _, _ in
            if !dragging { draft = nil; revert?.cancel() }
        }
    }
}

/// The ST3 Pro ambient light, like the official app's screen: on/off, animation, color. One code goes to the
/// scooter for each change (AmbientLight); turning it back on restores the style the scooter last had.
private struct AmbientLightControl<Label: View>: View {
    let current: Int?          // 0 = off, 1...15 = on with that style, nil = not reported yet
    let style: Int?            // the style the scooter holds, even while off
    let send: (Int) -> Void
    @ViewBuilder let label: () -> Label

    private var on: Bool { (current ?? 0) != 0 }
    private var code: Int {
        if let c = current, AmbientLight.isValidStyle(c) { return c }
        if let s = style, AmbientLight.isValidStyle(s) { return s }
        return AmbientLight.code(color: 4, animation: 2)
    }
    private static var swatches: [Color] { [.red, .green, .blue, .purple] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { on }, set: { send($0 ? code : 0) })) { label() }
            if on {
                Picker("Animation", selection: Binding(
                    get: { AmbientLight.animation(of: code) },
                    set: { send(AmbientLight.code(color: AmbientLight.color(of: code), animation: $0)) }
                )) {
                    ForEach(AmbientLight.animations.indices, id: \.self) { Text(AmbientLight.animations[$0]).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack {
                    let offered = AmbientLight.colors(for: AmbientLight.animation(of: code))
                    ForEach(offered, id: \.self) { i in
                        let selected = AmbientLight.color(of: code) == i
                        Button {
                            send(AmbientLight.code(color: i, animation: AmbientLight.animation(of: code)))
                        } label: {
                            Circle()
                                .fill(i < Self.swatches.count
                                      ? AnyShapeStyle(Self.swatches[i])
                                      : AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red],
                                                                      center: .center)))
                                .frame(width: 30, height: 30)
                                .padding(4)
                                .overlay(Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(AmbientLight.colors[i])
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        if i != offered.last { Spacer() }
                    }
                }
            }
        }
        .disabled(current == nil)
    }
}
