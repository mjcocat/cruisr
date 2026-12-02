import SwiftUI
import NaveeCore

/// Model-specific settings, grouped. Each control sends the ported write command and reflects the live
/// readback. Unverified controls (everything except Lock) are flagged, since they haven't been confirmed
/// on real hardware yet.
struct SettingsControlView: View {
    @EnvironmentObject var vm: ScooterViewModel

    var body: some View {
        List {
            Section {
                Label("Only Lock is confirmed on hardware. Other controls reproduce Volt's commands but are "
                      + "unverified — try them one at a time on a real scooter.", systemImage: "exclamationmark.triangle")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(vm.settingsGroups, id: \.0) { group, settings in
                Section(group.rawValue) {
                    ForEach(settings, id: \.key) { setting in
                        SettingRow(setting: setting)
                    }
                }
            }
        }
        .navigationTitle("Settings")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SettingRow: View {
    @EnvironmentObject var vm: ScooterViewModel
    let setting: ScooterSetting

    private var current: Int? { vm.currentValue(setting) }

    var body: some View {
        switch setting.kind {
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
            VStack(alignment: .leading, spacing: 6) {
                HStack { label; Spacer()
                    Text((current ?? 0) == 0 ? "Off" : "\(current ?? lo) km/h").foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { Double(current ?? 0 == 0 ? lo - 1 : current ?? lo) },
                        set: { vm.apply(setting, value: Int($0) < lo ? 0 : Int($0)) }
                    ),
                    in: Double(lo - 1)...Double(hi), step: 1
                )
            }
        }
    }

    private var label: some View {
        HStack(spacing: 6) {
            Text(setting.label)
            if !setting.verified {
                Image(systemName: "flask").font(.caption2).foregroundStyle(.orange)
            }
        }
    }
}
