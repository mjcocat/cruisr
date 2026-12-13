import SwiftUI
import NaveeCore

/// The handlebar PIN, and a short guide to adding the scooter to Apple's Find My (which pairs with Apple
/// directly; Cruisr sends nothing). Longer explanations sit behind the info buttons, like the Settings tab.
struct FindMyInfoView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @State private var openNotes: Set<String> = []

    var body: some View {
        List {
            if SettingsCatalog.offersPin(vm.advertisedID) {
                Section {
                    NavigationLink { PinSetupView() } label: {
                        Label("Set the handlebar PIN", systemImage: "key.horizontal")
                    }
                } header: {
                    InfoHeader("Handlebar PIN", id: "pin", open: $openNotes, about: "About the handlebar PIN")
                } footer: {
                    if openNotes.contains("pin") {
                        Text("Unlocks the scooter from its handlebar buttons. Proximity unlock (in Settings) needs a PIN set first.")
                    }
                }
            }

            Section {
                step(1, "Turn the scooter on and sign in to iCloud.")
                step(2, "Hold the brake and press the throttle three times.")
                step(3, "In Apple's Find My: Items → Add Item → Other Supported Item.")
            } header: {
                InfoHeader("Apple Find My", id: "findmy", open: $openNotes, about: "About Find My")
            } footer: {
                if openNotes.contains("findmy") {
                    Text("Find My is built into the scooter and pairs with Apple directly; Cruisr only shows the steps. The gesture can differ by model. If the scooter doesn't show up, it may need a firmware update. To move it to another Apple ID, remove it in Find My first.")
                }
            }
        }
        .navigationTitle("Find My & PIN")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.headline).foregroundStyle(.tint).frame(width: 20)
            Text(text).font(.callout)
        }
        .padding(.vertical, 2)
    }
}

/// About: version and attribution to Volt (MIT). Keeping attribution visible matters for the upstream project.
struct AboutView: View {
    private let credits = "An iOS port of Volt by JJRicks — the protocol, readings, owner-key logic and settings commands come from that project (MIT). This app is independent community work, not affiliated with or endorsed by NAVEE."

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Image("CruisrMark")
                        .resizable().scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                    Text("Cruisr").font(.title2).fontWeight(.semibold)
                    Text("Version \(version)").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section("Credits") {
                Text(credits).font(.callout).foregroundStyle(.secondary)
                Link("github.com/JJRicks/volt", destination: URL(string: "https://github.com/JJRicks/volt")!)
                    .font(.callout)
            }
            Section {
                NavigationLink { DisclaimerView() } label: { Text("Terms & disclaimer") }
                Link("Privacy policy", destination: URL(string: "https://github.com/mjcocat/cruisr/blob/main/docs/PRIVACY.md")!)
                Link("Source code and support", destination: URL(string: "https://github.com/mjcocat/cruisr")!)
                Link("Contact: cruisr@niiice.com", destination: URL(string: "mailto:cruisr@niiice.com")!)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
