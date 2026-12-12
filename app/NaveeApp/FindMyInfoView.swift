import SwiftUI
import NaveeCore

/// Walks through Apple Find My setup and proximity unlock. Find My needs no command from Cruisr: the handlebar
/// gesture puts the scooter's Find My chip into pairing mode, and Apple's own Find My app does the pairing
/// directly with the scooter. This screen is a guide, plus a link to set the handlebar PIN.
struct FindMyInfoView: View {
    @EnvironmentObject var vm: ScooterViewModel
    private let intro = "Two separate things. The handlebar PIN and proximity unlock are the scooter's own features, over Bluetooth. Apple Find My is Apple's — Cruisr only shows you how to set it up; the pairing happens in Apple's Find My app."

    var body: some View {
        List {
            Section { Text(intro).font(.callout) }

            Section {
                if SettingsCatalog.offersPin(vm.advertisedID) {
                    NavigationLink {
                        PinSetupView()
                    } label: {
                        Label("Set the handlebar PIN", systemImage: "key.horizontal")
                    }
                }
                NavigationLink {
                    ProximityInfoView()
                } label: {
                    Label("About proximity unlock", systemImage: "location.circle")
                }
            } header: {
                Text("On the scooter")
            } footer: {
                Text("Proximity unlock needs a handlebar PIN set first.")
            }

            Section {
                step(1, "Make sure the scooter is on and awake, and that you're signed in to iCloud on this iPhone.")
                step(2, "Put the scooter's Find My chip into pairing mode with the handlebar gesture: hold the brake and press the throttle three times. (Confirm the exact gesture for your scooter — it may differ.)")
                step(3, "Open Apple's Find My app → Items → Add Item → Other Supported Item, and follow the prompts. Apple pairs with the scooter directly.")
                step(4, "To move it to another Apple ID later, remove it in Find My first, then redo the gesture and pair again.")
            } header: {
                Text("Apple Find My")
            } footer: {
                Text("Find My is built into the scooter's firmware and talks to Apple directly — there's no setting for it in Cruisr or the NAVEE app, and nothing for Cruisr to send. If the scooter doesn't appear as an item to add, its Find My may not be active; the official app or a firmware update can enable it. Tracking always lives in Apple's Find My app.")
            }
        }
        .navigationTitle("Find My & PIN")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(.headline).foregroundStyle(.tint).frame(width: 20)
            Text(text).font(.callout)
        }
        .padding(.vertical, 2)
    }
}

/// Explains proximity unlock (a real `0x61` setting), and why Cruisr doesn't flip it on for you yet.
struct ProximityInfoView: View {
    private let body1 = "When it's on, the scooter unlocks as your paired phone comes near, and re-locks when you walk away. It falls back to the handlebar PIN when your phone isn't there, so a PIN must be set first."
    private let body2 = "Cruisr doesn't toggle proximity unlock yet: on iOS the phone has to be bonded with the scooter, and that pairing step still needs working out on a real scooter. For now, turn it on in the official NAVEE app once your PIN is set."

    var body: some View {
        List {
            Section { Text(body1).font(.callout) }
            Section { Text(body2).font(.callout).foregroundStyle(.secondary) }
        }
        .navigationTitle("Proximity unlock")
        .navigationBarTitleDisplayMode(.inline)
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
