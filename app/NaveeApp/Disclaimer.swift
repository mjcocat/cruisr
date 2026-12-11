import SwiftUI

/// Cruisr's terms of use and disclaimer: accepted once on first launch (and again whenever `version` goes up),
/// always readable from About. The same text is in docs/DISCLAIMER.md for the README and the App Store listing.
enum Disclaimer {
    /// Raise this when the terms change in substance; everyone is asked to accept them again.
    static let version = 2
    static let acceptedKey = "terms.acceptedVersion"

    struct Part: Identifiable { let title: String; let text: String; var id: String { title } }

    struct Point: Identifiable { let symbol: String; let text: String; var id: String { text } }

    /// The short version shown on the first-launch screen.
    static let summary: [Point] = [
        Point(symbol: "building.2", text: "Cruisr is an independent app. It isn't made, endorsed or supported by NAVEE."),
        Point(symbol: "exclamationmark.triangle", text: "You use it at your own risk. Changing settings changes how your scooter rides, can void its warranty, and may not be legal where you ride, for example a higher top speed."),
        Point(symbol: "flask", text: "Controls marked with a flask haven't been tested on your model. Change settings only while parked."),
        Point(symbol: "iphone.slash", text: "Never use your phone while riding."),
    ]

    static let full: [Part] = [
        Part(title: "Not affiliated with NAVEE",
             text: "Cruisr is independent community software. It is not made, endorsed, sponsored or supported by NAVEE or its affiliates. NAVEE and its model names are trademarks of their owner, used here only to say which scooters Cruisr works with. For warranty, repairs and official support, contact NAVEE."),
        Part(title: "No warranty",
             text: "Cruisr is provided \"as is\" and \"as available\", without warranties of any kind, express or implied, including merchantability, fitness for a particular purpose and non-infringement. Readings and estimates such as battery level, range, speed, time to full, battery health and Cruisr Intelligence's insights and predictions can be wrong or out of date. Don't rely on them where a mistake could put you at risk."),
        Part(title: "Your responsibility",
             text: "You decide how your scooter is set up and how you ride it. Settings such as top speed, start speed, energy recovery, cruise control, traction control, lights and locks change how the scooter behaves. Changing them may void the manufacturer's warranty and may be against the law where you ride: many places limit e-scooter speed, power and where you may ride. Follow local laws, the manufacturer's instructions and safety advice, and wear protective gear."),
        Part(title: "Controls not tested on your model",
             text: "Cruisr's knowledge of NAVEE scooters comes from the open-source Volt project, the behaviour of NAVEE's own app and reports from owners. Only a few models have been checked on real scooters. A control marked with a flask is one NAVEE's app sends to your model but that hasn't been confirmed on it; experimental controls, off by default, are ones NAVEE's app doesn't offer for your model at all. Any of them may not work, may be ignored by your scooter's firmware, or may behave unexpectedly. Cruisr only sends a change while the scooter reports it's stopped, and checks the result, but it can't guarantee the outcome. Change settings only while parked, and check the scooter behaves as expected before riding."),
        Part(title: "Don't use your phone while riding",
             text: "Set up navigation, settings and anything else before you set off. Cruisr's spoken prompts and Lock Screen display are there so you don't need to look at your phone."),
        Part(title: "Limitation of liability",
             text: "To the fullest extent permitted by law, the developer of Cruisr is not liable for any damage to your scooter or other property, personal injury, fines, loss of data, or any indirect, incidental or consequential loss arising from installing or using Cruisr or from any change it makes to your scooter, even if told such loss was possible. Where liability can't be excluded, it is limited to the amount you paid for Cruisr. Nothing here limits any liability or consumer right that the law where you live doesn't allow to be limited."),
        Part(title: "Changes",
             text: "These terms may be updated. When they change in substance, Cruisr asks you to read and accept them again before you continue."),
    ]
}

/// First launch: the summary, a link to the full terms, and one button to accept. Covers the whole app until
/// accepted.
struct DisclaimerGate: View {
    @AppStorage(Disclaimer.acceptedKey) private var accepted = 0
    @State private var showFull = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Image("CruisrMark")
                        .resizable().scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .frame(maxWidth: .infinity)
                    Text("Before you ride").font(.title2.bold()).frame(maxWidth: .infinity)
                    ForEach(Disclaimer.summary) { item in
                        Label {
                            Text(item.text.localized).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: item.symbol).foregroundStyle(Theme.accentText)
                        }
                    }
                    Button { showFull = true } label: {
                        Label("Read the full terms", systemImage: "doc.text")
                    }
                    .font(.callout)
                }
                .padding(24)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button { accepted = Disclaimer.version } label: {
                        Text("I understand and accept").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).controlSize(.large)
                    Text("By continuing you accept Cruisr's terms of use.")
                        .font(.caption).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 24).padding(.vertical, 12)
                .background(Theme.bg)
            }
            .navigationDestination(isPresented: $showFull) { DisclaimerView() }
        }
        .background(Theme.bg.ignoresSafeArea())
    }
}

/// The full terms, from About (and the first-launch screen).
struct DisclaimerView: View {
    @AppStorage(Disclaimer.acceptedKey) private var accepted = 0

    var body: some View {
        List {
            ForEach(Disclaimer.full) { part in
                Section(part.title.localized) {
                    Text(part.text.localized).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if accepted >= Disclaimer.version {
                Section {
                    Label("You accepted these terms.", systemImage: "checkmark.seal").foregroundStyle(Theme.ok)
                        .font(.footnote)
                }
            }
        }
        .navigationTitle("Terms & disclaimer")
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension View {
    /// Covers the app with the first-launch terms until they're accepted.
    func termsGate() -> some View { modifier(TermsGate()) }
}

private struct TermsGate: ViewModifier {
    @AppStorage(Disclaimer.acceptedKey) private var accepted = 0
    func body(content: Content) -> some View {
        content.overlay {
            if accepted < Disclaimer.version { DisclaimerGate().transition(.opacity) }
        }
        .animation(.easeInOut(duration: 0.25), value: accepted)
    }
}
