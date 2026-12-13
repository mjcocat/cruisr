import SwiftUI
import NaveeCore

/// Model-specific settings, grouped, following Volt's per-model rules. Each change goes through the session's
/// gate (fresh status, stopped, and per control unlocked or firmware read) and is confirmed by reading it back.
/// Controls not yet confirmed on this model's hardware are flagged with a flask.
struct SettingsControlView: View {
    @EnvironmentObject var vm: ScooterViewModel
    /// Group notes and the flask note are tucked behind info buttons; these are the open ones.
    @State private var openNotes: Set<String> = []

    var body: some View {
        List {
            if openNotes.contains("flask") {
                Section {
                    Label(SettingHelp.flask.localized, systemImage: "flask")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            ForEach(vm.settingsGroups, id: \.0) { group, settings in
                Section {
                    if openNotes.contains(group.rawValue), let note = SettingHelp.note(for: group) {
                        Text(note.localized).font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(settings.filter { !LightGroupRow.isPart($0, of: settings) }, id: \.key) { setting in
                        if let parts = LightGroupRow.parts(of: setting, in: settings) {
                            LightGroupRow(light: setting, mode: parts.mode, color: parts.color, boost: parts.boost)
                        } else {
                            SettingRow(setting: setting)
                        }
                    }
                } header: {
                    HStack {
                        Text(group.rawValue.localized)
                        Spacer()
                        if SettingHelp.note(for: group) != nil {
                            InfoToggle(isOn: noteBinding(group.rawValue), label: "About \(group.rawValue.localized) settings")
                        }
                    }
                }
            }
            Section("About this scooter") {
                LabeledContent("Model", value: vm.modelName)
                if let s = vm.readings.serial { LabeledContent("Serial", value: s) }
                LabeledContent("Dashboard firmware", value: vm.readings.meterVersion ?? "—")
                LabeledContent("Controller firmware", value: vm.readings.controllerVersion ?? "—")
                LabeledContent("Battery firmware", value: vm.readings.batteryVersion ?? "—")
            }
            if vm.hasExperimentalControls {
                Section {
                    Toggle("Show experimental controls", isOn: $vm.showExperimental)
                } footer: {
                    Text("Controls the official NAVEE app hides on this model, which Volt offers only as experiments.")
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                InfoToggle(isOn: noteBinding("flask"), label: "How changes are sent")
            }
        }
        .animation(.easeInOut(duration: 0.2), value: openNotes)
    }

    private func noteBinding(_ id: String) -> Binding<Bool> {
        Binding(get: { openNotes.contains(id) },
                set: { if $0 { openNotes.insert(id) } else { openNotes.remove(id) } })
    }
}

/// An "i" button that opens and closes a note. Borderless, so inside a row it doesn't trigger the row's control.
struct InfoToggle: View {
    @Binding var isOn: Bool
    let label: LocalizedStringKey
    var body: some View {
        Button { isOn.toggle() } label: {
            Image(systemName: isOn ? "info.circle.fill" : "info.circle")
                .foregroundStyle(Theme.accentText)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "Shown" : "Hidden")
    }
}

/// A section header with an info button that shows or hides the section's note, as on Settings & controls.
/// `open` holds the ids of the notes showing; put the note in the section's footer behind `open.contains(id)`.
struct InfoHeader: View {
    let title: LocalizedStringKey?
    let id: String
    @Binding var open: Set<String>
    let about: LocalizedStringKey

    init(_ title: LocalizedStringKey?, id: String, open: Binding<Set<String>>, about: LocalizedStringKey) {
        self.title = title; self.id = id; self._open = open; self.about = about
    }

    var body: some View {
        HStack {
            if let title { Text(title) }
            Spacer()
            InfoToggle(isOn: Binding(get: { open.contains(id) },
                                     set: { if $0 { open.insert(id) } else { open.remove(id) } }),
                       label: about)
        }
    }
}

private struct SettingRow: View {
    @EnvironmentObject var vm: ScooterViewModel
    let setting: ScooterSetting
    @State private var showHelp = false
    /// A top speed above NAVEE's own limit for this model, waiting for the rider to acknowledge the warning.
    @State private var pendingFastSpeed: Int?

    private var current: Int? { vm.currentValue(setting) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            control
            if showHelp, let help = SettingHelp.text(for: setting.key) {
                Text(help.localized).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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
            // The menu is its own Equatable view with no link to the live readings, so the many status frames
            // a second don't redraw it (redrawing an open menu made it flash).
            ChoiceMenu(title: setting.label.localized,
                       hasHelp: SettingHelp.text(for: setting.key) != nil,
                       badge: badge,
                       showHelp: $showHelp,
                       selected: current ?? options.first?.value ?? 0,
                       items: menuItems(options),
                       onSelect: { v in
                           if isTopSpeed, TopSpeedAdvisory.needsAcknowledgement(model: vm.advertisedID, kmh: v) {
                               pendingFastSpeed = v   // ask first; nothing is sent until they confirm
                           } else {
                               vm.apply(setting, value: v)
                           }
                       })
            .equatable()
            .alert("Above NAVEE's limit for this scooter", isPresented: Binding(
                get: { pendingFastSpeed != nil }, set: { if !$0 { pendingFastSpeed = nil } })) {
                Button("Set \(pendingSpeedText) anyway", role: .destructive) {
                    if let v = pendingFastSpeed { vm.apply(setting, value: v) }
                    pendingFastSpeed = nil
                }
                Button("Cancel", role: .cancel) { pendingFastSpeed = nil }
            } message: {
                Text(fastSpeedWarning)
            }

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

    private var isTopSpeed: Bool { setting.key == "maximum_speed" }

    /// The menu's rows: plain text with no branches, so the open menu keeps its identity between updates.
    private func menuItems(_ options: [SettingOption]) -> [ChoiceMenu.Item] {
        options.map { o in
            var text = Units.speedOptionLabel(o.label, metric: vm.useMetric).localized
            if isTopSpeed, TopSpeedAdvisory.needsAcknowledgement(model: vm.advertisedID, kmh: o.value) {
                text += " · " + String(localized: "not recommended")
            }
            return .init(value: o.value, text: text)
        }
    }

    private func speedText(_ kmh: Int) -> String {
        vm.useMetric ? "\(kmh) km/h" : "\(Int(Units.speedValue(Double(kmh), metric: false).rounded())) mph"
    }

    private var pendingSpeedText: String { pendingFastSpeed.map(speedText) ?? "" }

    private var fastSpeedWarning: String {
        let limit = TopSpeedAdvisory.officialMaxKmh(forModel: vm.advertisedID).map(speedText) ?? ""
        return "NAVEE's own app stops at \(limit) for the \(ModelCatalog.name(for: vm.advertisedID)), and going above it is not recommended. The brakes, tires and motor weren't specified for \(pendingSpeedText), and riding that fast may be against the law where you ride. Continue only if you understand and accept the risk."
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

    private var badge: ChoiceMenu.Badge? {
        switch setting.evidence(for: vm.advertisedID) {
        case .official?: return .flask
        case .experimental?: return .experimental
        default: return nil
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(setting.label.localized)
            if SettingHelp.text(for: setting.key) != nil {
                InfoToggle(isOn: $showHelp, label: "What \(setting.label.localized) does")
            }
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

/// A setting's choice menu. It only redraws when what it shows changes (its value, rows or help state), not on
/// every status frame from the scooter, which kept an open menu flashing.
private struct ChoiceMenu: View, Equatable {
    struct Item: Equatable { let value: Int; let text: String }
    enum Badge: Equatable { case flask, experimental }

    let title: String
    let hasHelp: Bool
    let badge: Badge?
    @Binding var showHelp: Bool
    let selected: Int
    let items: [Item]
    let onSelect: (Int) -> Void

    static func == (l: Self, r: Self) -> Bool {
        l.title == r.title && l.hasHelp == r.hasHelp && l.badge == r.badge && l.showHelp == r.showHelp
            && l.selected == r.selected && l.items == r.items
    }

    var body: some View {
        Picker(selection: Binding(get: { selected }, set: onSelect)) {
            ForEach(items, id: \.value) { Text($0.text).tag($0.value) }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                if hasHelp { InfoToggle(isOn: $showHelp, label: "What \(title) does") }
                switch badge {
                case .flask?: Image(systemName: "flask").font(.caption2).foregroundStyle(.orange)
                case .experimental?: Text("Experimental").font(.caption2).foregroundStyle(.orange)
                case nil: EmptyView()
                }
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

/// A strip or star light (UT5 MAX and the models Volt maps them on), like the official app's screen and the ST3 Pro's
/// ambient light: on/off, then while on a mode and a color for normal riding and one for Boost. Each part is its own
/// setting (key_light, key_pattern, key_color, key_boost_color) and is sent and confirmed on its own.
private struct LightGroupRow: View {
    @EnvironmentObject var vm: ScooterViewModel
    let light: ScooterSetting
    let mode: ScooterSetting?
    let color: ScooterSetting?
    let boost: ScooterSetting?
    @State private var showHelp = false

    private static let partSuffixes = ["_pattern", "_boost_color", "_color"]

    /// A light's mode or color setting, shown inside its light's row rather than on a row of its own.
    static func isPart(_ s: ScooterSetting, of list: [ScooterSetting]) -> Bool {
        guard let suffix = partSuffixes.first(where: { s.key.hasSuffix($0) }) else { return false }
        let base = String(s.key.dropLast(suffix.count))
        return list.contains { $0.key == base + "_light" }
    }

    /// The parts of a light whose key ends in _light and has at least one part, else nil (an ordinary toggle).
    static func parts(of s: ScooterSetting, in list: [ScooterSetting])
        -> (mode: ScooterSetting?, color: ScooterSetting?, boost: ScooterSetting?)? {
        guard s.key.hasSuffix("_light") else { return nil }
        let base = String(s.key.dropLast("_light".count))
        func find(_ suffix: String) -> ScooterSetting? { list.first { $0.key == base + suffix } }
        let p = (mode: find("_pattern"), color: find("_color"), boost: find("_boost_color"))
        return p.mode == nil && p.color == nil && p.boost == nil ? nil : p
    }

    private var current: Int? { vm.currentValue(light) }
    private var on: Bool { (current ?? 0) == 1 }
    private var keys: [String] { [light, mode, color, boost].compactMap { $0?.key } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { on }, set: { vm.apply(light, value: $0 ? 1 : 0) })) { label }
                .disabled(current == nil)
            if showHelp, let help = SettingHelp.text(for: light.key) {
                Text(help.localized).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if on {
                if let mode, let options = choices(mode) {
                    Picker(mode.label.localized, selection: Binding(
                        get: { vm.currentValue(mode) ?? options.first?.value ?? 0 },
                        set: { vm.apply(mode, value: $0) }
                    )) {
                        ForEach(options, id: \.value) { Text(Self.short($0.label).localized).tag($0.value) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(vm.currentValue(mode) == nil)
                }
                if let color { swatches(color, title: "Standard") }
                if let boost { swatches(boost, title: "Boost") }
            }
            if let last = vm.lastChangeKey, keys.contains(last), let m = vm.changeMessage {
                Text(m).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func choices(_ s: ScooterSetting) -> [SettingOption]? {
        if case .choice(let options) = s.kind(for: vm.advertisedID) { return options }
        return nil
    }

    /// Segment titles short enough to fit three across.
    private static func short(_ label: String) -> String { label == "Sync with headlight" ? "With headlight" : label }

    @ViewBuilder private func swatches(_ setting: ScooterSetting, title: String) -> some View {
        if let options = choices(setting) {
            let selected = vm.currentValue(setting)
            HStack(spacing: 14) {
                Text(title.localized).font(.subheadline).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                ForEach(options, id: \.value) { o in
                    Button { vm.apply(setting, value: o.value) } label: {
                        Circle()
                            .fill(Self.swatch(o.label))
                            .frame(width: 30, height: 30)
                            .padding(4)
                            .overlay(Circle().strokeBorder(selected == o.value ? Color.primary : .clear, lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title.localized) \(o.label.localized)")
                    .accessibilityAddTraits(selected == o.value ? .isSelected : [])
                }
                Spacer(minLength: 0)
            }
            .disabled(selected == nil)
        }
    }

    /// Swatch colors by the option's name; ice blue is the official app's teal.
    private static func swatch(_ label: String) -> AnyShapeStyle {
        switch label {
        case "Ice blue": return AnyShapeStyle(Color(red: 0.0, green: 0.62, blue: 0.62))
        case "Red": return AnyShapeStyle(Color.red)
        case "Blue": return AnyShapeStyle(Color.blue)
        case "Green": return AnyShapeStyle(Color.green)
        case "Purple": return AnyShapeStyle(Color.purple)
        default: return AnyShapeStyle(AngularGradient(colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center))
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(light.label.localized)
            if SettingHelp.text(for: light.key) != nil {
                InfoToggle(isOn: $showHelp, label: "What \(light.label.localized) does")
            }
            switch light.evidence(for: vm.advertisedID) {
            case .official?: Image(systemName: "flask").font(.caption2).foregroundStyle(.orange)
            case .experimental?: Text("Experimental").font(.caption2).foregroundStyle(.orange)
            default: EmptyView()
            }
        }
    }
}

