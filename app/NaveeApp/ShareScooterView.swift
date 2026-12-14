import SwiftUI
import CoreImage.CIFilterBuiltins
import NaveeCore

/// Share one of your own scooters with a family member: a QR code to scan in person, or a link to send.
/// The invite carries your owner key, so it's behind Face ID / passcode and expires after a day.
struct ShareScooterView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss
    let scooter: SavedScooter
    @State private var invite: ScooterShare?
    @State private var unlockFailed = false

    var body: some View {
        NavigationStack {
            Form {
                if let invite {
                    Section {
                        VStack(spacing: 12) {
                            if let qr = Self.qrImage(invite.url.absoluteString) {
                                Image(uiImage: qr).interpolation(.none).resizable().scaledToFit()
                                    .frame(maxWidth: 240)
                                    .padding(12)
                                    .background(Color.white, in: RoundedRectangle(cornerRadius: 16))
                            }
                            Text("On their phone: Cruisr → Add a shared scooter → Scan their QR code. The iPhone Camera app works too.")
                                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                    }
                    Section {
                        ShareLink(item: invite.url.absoluteString,
                                  subject: Text("\(scooter.name) in Cruisr"),
                                  message: Text("Open this in Cruisr to add \(scooter.name). It expires in 24 hours.")) {
                            Label("Send invite link instead", systemImage: "square.and.arrow.up")
                        }
                    } footer: {
                        Text("They tap Add a shared scooter in Cruisr and paste it. Works until \(Date(timeIntervalSince1970: invite.expires).formatted(date: .abbreviated, time: .shortened)).")
                    }
                    Section("What they get") {
                        Label("Everything you can do with \(scooter.name): lock, settings, rides, navigation", systemImage: "checkmark.circle")
                        Label("They can't share it with anyone else from Cruisr", systemImage: "person.badge.minus")
                        Label("It carries your owner key, which every scooter on your NAVEE account accepts. Cruisr only uses it for this one, but only share with people you'd give a house key to.", systemImage: "key")
                        Label("There's no way to take it back later short of re-pairing the scooter with a new key.", systemImage: "exclamationmark.triangle")
                    }
                    .font(.footnote)
                } else if unlockFailed {
                    Section {
                        Text("Unlock with Face ID or your passcode to share a scooter.").foregroundStyle(Theme.muted)
                        Button("Try again") { Task { await unlock() } }
                    }
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Share \(scooter.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await unlock() }
        }
    }

    private func unlock() async {
        unlockFailed = false
        if await AppLock.authenticate(reason: "Share \(scooter.name)") {
            invite = vm.invite(for: scooter)
        } else {
            unlockFailed = true
        }
    }

    static func qrImage(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// Paste an invite someone sent.
struct AddSharedScooterView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var scanning = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button {
                        scanning = true
                    } label: {
                        Label("Scan their QR code", systemImage: "qrcode.viewfinder")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("With the owner next to you: they open Share on their scooter, you scan the code.")
                }
                Section {
                    TextField("cruisr://share#…", text: $text, axis: .vertical)
                        .lineLimit(3...6)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .font(.system(.footnote, design: .monospaced))
                    PasteButton(payloadType: String.self) { items in text = items.first ?? "" }
                } header: {
                    Text("Or paste an invite link")
                } footer: {
                    Text("The link the scooter's owner sent you, starting cruisr://share.")
                }
            }
            .fullScreenCover(isPresented: $scanning) {
                QRScannerSheet { code in
                    scanning = false
                    vm.open(inviteText: code)
                    dismiss()
                }
            }
            .navigationTitle("Add a shared scooter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Next") { vm.open(inviteText: text); dismiss() }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

/// Accept prompt for an opened invite, plus errors. Attached once at the app root.
struct SharedScooterPrompt: ViewModifier {
    @EnvironmentObject var vm: ScooterViewModel
    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                if url.scheme == ScooterShare.scheme { vm.open(inviteText: url.absoluteString) }
            }
            .alert(vm.pendingShare.map { String(localized: "Add \($0.name)?") } ?? "",
                   isPresented: Binding(get: { vm.pendingShare != nil }, set: { if !$0 { vm.pendingShare = nil } })) {
                Button("Add scooter") { vm.acceptPendingShare() }
                Button("Cancel", role: .cancel) { vm.pendingShare = nil }
            } message: {
                if let s = vm.pendingShare {
                    Text("\(ModelCatalog.name(for: s.modelID)), serial ending \(String(s.serial.suffix(4))). You'll be able to do everything its owner can in Cruisr. Only add it if you know who sent it.")
                }
            }
            .alert(vm.justAddedShare.map { String(localized: "Added \($0.name)") } ?? "",
                   isPresented: Binding(get: { vm.justAddedShare != nil }, set: { if !$0 { vm.justAddedShare = nil } })) {
                Button("Connect now") { vm.connectJustAdded() }
                Button("Later", role: .cancel) { vm.justAddedShare = nil }
            } message: {
                if let s = vm.justAddedShare {
                    if vm.isReady && !vm.isDemo {
                        Text("Connect to it now? Cruisr disconnects from \(vm.displayName) first; it stays saved. You can also switch later from the scooter name on the Scooter tab, or You → Your scooters.")
                    } else {
                        Text("Connect to it now? Switch \(s.name) on and keep it nearby. You can also connect later from You → Your scooters.")
                    }
                }
            }
            .alert("Can't add that scooter",
                   isPresented: Binding(get: { vm.shareError != nil }, set: { if !$0 { vm.shareError = nil } })) {
                Button("OK", role: .cancel) { vm.shareError = nil }
            } message: { Text(vm.shareError ?? "") }
    }
}

extension View {
    func sharedScooterPrompt() -> some View { modifier(SharedScooterPrompt()) }
}
