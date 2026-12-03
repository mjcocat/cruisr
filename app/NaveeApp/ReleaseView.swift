import SwiftUI
import NaveeCore

/// Release (unbind) the scooter so another app or a new key can own it — the only way to hand a scooter that
/// Cruisr owns back to the official NAVEE app. This is consequential, so it's gated hard:
///   - only while the scooter is connected and stopped,
///   - the person has to type RELEASE to arm the button,
///   - a final confirmation dialog spells out that the scooter becomes unowned,
///   - on success Cruisr forgets the scooter and disconnects.
struct ReleaseView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var typed = ""
    @State private var confirm = false

    private var armed: Bool { typed.trimmingCharacters(in: .whitespaces).uppercased() == "RELEASE" }

    var body: some View {
        List {
            Section {
                Text("Releasing tells the scooter to forget its owner. After that, the next app or key offered "
                     + "to it — including the official NAVEE app, or anyone nearby — can claim it, until you "
                     + "bind it again.")
                    .font(.callout)
            }

            Section {
                Label("Do this when you want to go back to the NAVEE app", systemImage: "arrow.uturn.backward")
                    .font(.callout).foregroundStyle(.secondary)
                Label("Afterwards, bind it again promptly so no one else can", systemImage: "exclamationmark.shield")
                    .font(.callout).foregroundStyle(Theme.orange)
            }

            Section {
                TextField("Type RELEASE to confirm", text: $typed)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
            } footer: {
                if let why = vm.releaseRefusal {
                    Text(why.description)
                } else if let m = vm.changeMessage {
                    Text(m)
                } else {
                    Text("Only while the scooter is connected and stopped.")
                }
            }

            Section {
                Button(role: .destructive) {
                    confirm = true
                } label: {
                    Label("Release this scooter", systemImage: "link.badge.minus")
                }
                .disabled(!armed || vm.releaseRefusal != nil)
            }
        }
        .navigationTitle("Release scooter")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Release this scooter?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Release", role: .destructive) {
                Task {
                    guard await AppLock.authenticate(reason: "Release this scooter") else { return }
                    vm.release()
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The scooter will become unowned and Cruisr will forget it. Bind it again in the NAVEE app or "
                 + "in Cruisr before leaving it unattended.")
        }
    }
}
