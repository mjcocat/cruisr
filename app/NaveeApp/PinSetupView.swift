import SwiftUI
import NaveeCore

/// Set or turn off the scooter's 4-digit handlebar PIN, with guard rails:
///   - the PIN is typed twice and must match before it can be sent,
///   - obvious PINs (0000, 1234, all-same) get a warning,
///   - it's only sent when the scooter is connected, stopped and has just reported a fresh status (the gate),
///   - sending is confirmed in an alert first, and the fields are cleared afterwards,
///   - Cruisr never stores the PIN. Like the official app, it can ask the scooter for it and show it for a few
///     seconds when the owner taps Show.
///   - "Turn off" only appears when the scooter reports a PIN turned on (0x7A, read once per connection).
struct PinSetupView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @FocusState private var focus: Field?
    @State private var pin = ""
    @State private var confirm = ""
    @State private var confirmSend = false
    @State private var confirmClear = false

    private enum Field { case pin, confirm }

    private var digitsOK: Bool { pin.count == 4 && pin.allSatisfy(\.isNumber) }
    private var matches: Bool { digitsOK && pin == confirm }
    private var weak: Bool {
        guard digitsOK else { return false }
        let bad = ["0000", "1234", "1111", "2222", "3333", "4444", "5555", "6666", "7777", "8888", "9999", "0123", "9876"]
        return bad.contains(pin) || Set(pin).count == 1
    }

    var body: some View {
        List {
            Section {
                Text("The handlebar PIN is the four digits you enter on the scooter's dash to unlock it when "
                     + "your phone isn't there. Proximity unlock needs one set.")
                    .font(.callout).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text("Handlebar PIN")
                    Spacer()
                    switch vm.pinEnabled {
                    case true?: Text("On").foregroundStyle(Theme.ok)
                    case false?: Text("Off").foregroundStyle(.secondary)
                    case nil: Text(vm.isReady || vm.isDemo ? "Checking…" : "—").foregroundStyle(.secondary)
                    }
                }
                if vm.pinEnabled == true {
                    if let shown = vm.revealedPin {
                        HStack {
                            Text(shown).font(.system(.title2, design: .monospaced)).fontWeight(.semibold)
                            Spacer()
                            Button("Hide") { vm.hidePin() }
                        }
                    } else {
                        Button {
                            Task { if await AppLock.authenticate(reason: "Show the handlebar PIN") { vm.revealPin() } }
                        } label: { Label("Show current PIN", systemImage: "eye") }
                            .disabled(vm.pinRefusal != nil)
                    }
                }
            } footer: {
                if vm.revealedPin != nil { Text("Hides again in a few seconds. Cruisr doesn't save it.") }
            }

            Section {
                PinField(text: $pin, placeholder: "4 digits").focused($focus, equals: .pin)
                PinField(text: $confirm, placeholder: "Re-enter to confirm").focused($focus, equals: .confirm)
                if !pin.isEmpty && !confirm.isEmpty && !matches {
                    Label("The two entries don't match", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.orange)
                }
                if weak {
                    Label("That PIN is easy to guess — consider a less obvious one", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.orange)
                }
            } header: {
                Text(vm.pinEnabled == true ? "Change PIN" : "New PIN")
            } footer: {
                Text("Write it down somewhere safe. You'll need it on the handlebar when your phone isn't with you.")
            }

            Section {
                Button {
                    focus = nil
                    confirmSend = true
                } label: {
                    Label("Set this PIN", systemImage: "lock.rotation")
                }
                .disabled(!matches || vm.pinRefusal != nil)
            } footer: {
                if let why = vm.pinRefusal {
                    Text(why.description)
                } else if let m = vm.changeMessage {
                    Text(m)
                } else {
                    Text("Sent only while the scooter is connected and stopped, and confirmed by the scooter.")
                }
            }

            if vm.pinEnabled == true {
                Section {
                    Button(role: .destructive) {
                        confirmClear = true
                    } label: {
                        Label("Turn off the handlebar PIN", systemImage: "lock.open")
                    }
                    .disabled(vm.pinRefusal != nil)
                } footer: {
                    Text("Removes the PIN lock. Proximity unlock won't work without a PIN.")
                }
            }
        }
        .navigationTitle("Handlebar PIN")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { focus = .pin }
        .onDisappear { vm.hidePin() }
        .confirmationDialog("Set the handlebar PIN to these four digits?", isPresented: $confirmSend, titleVisibility: .visible) {
            Button(vm.pinEnabled == true ? "Change PIN" : "Set PIN") {
                vm.setPin(pin.compactMap { $0.wholeNumberValue })
                pin = ""; confirm = ""
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You'll enter this on the scooter's handlebar to unlock it. Make sure you've written it down.")
        }
        .confirmationDialog("Turn off the handlebar PIN?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Turn off PIN", role: .destructive) { vm.clearPin(); pin = ""; confirm = "" }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The scooter will no longer require a PIN at the handlebar, and proximity unlock will stop working.")
        }
    }
}

/// A masked 4-digit numeric field.
private struct PinField: View {
    @Binding var text: String
    let placeholder: String

    var body: some View {
        SecureField(placeholder, text: $text)
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .font(.system(.body, design: .monospaced))
            .onChange(of: text) { _, v in
                let digits = v.filter(\.isNumber)
                text = String(digits.prefix(4))
            }
    }
}
