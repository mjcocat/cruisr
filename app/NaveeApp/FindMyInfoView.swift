import SwiftUI
import NaveeCore

/// Explains proximity unlock and Apple Find My for NAVEE scooters. Proximity is a real setting (toggle in
/// Settings). Find My binding is done in Apple's Find My app after the scooter broadcasts; the command to
/// enable that broadcast isn't known to this app yet, so this screen documents the official steps.
struct FindMyInfoView: View {
    var body: some View {
        List {
            Section {
                Text("Two different features. Proximity unlock is handled by the scooter over Bluetooth and is "
                     + "a setting in this app. Find My uses Apple's network and is set up in Apple's Find My app.")
                    .font(.callout)
            }

            Section("Proximity unlock") {
                Text("When on, the scooter unlocks as your paired phone comes near. Turn it on under Settings → "
                     + "Security. It needs the handlebar PIN set and the phone paired with the scooter first. On "
                     + "iOS the pairing prompt appears when the scooter asks for it — this part still needs "
                     + "testing on a real scooter.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section("Apple Find My") {
                step(1, "In the NAVEE app, power on and bind the scooter, then Laboratory Features → Enable Find My.")
                step(2, "On the scooter, hold the brake and press the throttle 3 times to start Find My broadcast mode.")
                step(3, "Open Apple's Find My app → Add Other Item, and follow the prompts to bind the scooter.")
                step(4, "To remove it: with the scooter on and neither locked nor charging, hold the brake and press the throttle 5 times (factory reset).")
            } footer: {
                Text("Source: NAVEE support. Not all models include Find My hardware. This app can't yet send the "
                     + "\u{201C}Enable Find My\u{201D} command — that command still has to be found (sniffer or NAVEE "
                     + "source) and added. Tracking always happens in Apple's Find My app, not here.")
            }
        }
        .navigationTitle("Find My & proximity")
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

/// About: version and attribution to Volt (MIT). Keeping attribution visible matters for the upstream project.
struct AboutView: View {
    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.1"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(v) (\(b))"
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "bolt.fill").font(.system(size: 40)).foregroundStyle(.tint)
                    Text("NaveeApp").font(.title2).fontWeight(.semibold)
                    Text("Version \(version)").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section("Credits") {
                Text("An iOS port of Volt by JJRicks — the protocol, readings, owner-key logic and settings "
                     + "commands come from that project (MIT). This app is independent community work, not "
                     + "affiliated with or endorsed by NAVEE.")
                    .font(.callout).foregroundStyle(.secondary)
                Link("github.com/JJRicks/volt", destination: URL(string: "https://github.com/JJRicks/volt")!)
                    .font(.callout)
            }
        }
        .navigationTitle("About")
        .navigationBarTitleDisplayMode(.inline)
    }
}
