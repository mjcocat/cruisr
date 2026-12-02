import SwiftUI
import NaveeCore

/// Explains the owner key and the Android-free ways to get it, and lets you turn your NAVEE account's
/// numeric user ID straight into a key. The owner key is six bytes (12 hex) the scooter accepts as its
/// owner — your NAVEE account's user ID with an 0x88 marker. Daily use needs no account or server once
/// you have it.
struct OwnerKeyHelpView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var userIDText = ""

    /// The key derived from the typed decimal user ID, if it's a valid number that fits in six bytes.
    private var keyFromUserID: OwnerKey? {
        let digits = userIDText.filter(\.isNumber)
        guard !digits.isEmpty, let id = UInt64(digits) else { return nil }
        return OwnerKey.fromUserID(id)
    }

    var body: some View {
        List {
            Section {
                Text("The owner key is six bytes (12 hex digits) your scooter accepts as its owner. It's your "
                     + "NAVEE account's user ID with an 88 marker. You need it once; after that, connecting "
                     + "needs no account or internet.")
                    .font(.callout)
            }

            // The friendliest path: no account at all, for a scooter not yet in the NAVEE app.
            Section {
                Button {
                    vm.ownerKeyHex = OwnerKey.generate().hex
                    dismiss()
                } label: {
                    Label("Make a new key", systemImage: "sparkles")
                }
                .tint(Theme.accent)
            } header: {
                Text("Easiest — new or unbound scooter")
            } footer: {
                Text("If the scooter has never been added to the NAVEE app (or you remove it there first), it "
                     + "adopts the first key it's offered. One tap and you're set — nothing to look up. The "
                     + "official app can take it back later if you release it here first.")
            }

            // Turn a decimal account user ID into the key, in-place.
            Section {
                TextField("NAVEE account user ID (digits)", text: $userIDText)
                    .keyboardType(.numberPad)
                    .font(.system(.body, design: .monospaced))
                if let key = keyFromUserID {
                    Label("Key: \(key.hex)", systemImage: "checkmark.circle.fill")
                        .font(.footnote).foregroundStyle(Theme.ok)
                    Button {
                        vm.ownerKeyHex = key.hex
                        dismiss()
                    } label: {
                        Label("Use this ID", systemImage: "arrow.right.circle")
                    }
                    .tint(Theme.accent)
                } else if !userIDText.isEmpty {
                    Label("Not a valid user ID", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(Theme.orange)
                }
            } header: {
                Text("Use your account — works alongside the NAVEE app")
            } footer: {
                Text("Your key is just your account's user ID (a number up to 10 digits). Reconstruct it here "
                     + "and both apps share the same key, so the official app keeps working. See below for how "
                     + "to read that number off your iPhone — no Android needed.")
            }

            Section("How to find your user ID on iPhone") {
                route("Capture it from the NAVEE login", "lock.shield",
                      "Install Proxyman (free) from the App Store — it records your own app traffic on-device, "
                      + "no computer or jailbreak. Turn on its capture, open NAVEE, and sign out then back in. "
                      + "Filter for lj.naveetech.com, open the login response, and read the userId field — that's "
                      + "the number you type above. Your password stays in NAVEE; the app never sees it.")
                route("Sniff the Bluetooth owner-check", "dot.radiowaves.left.and.right",
                      "Prefer not to touch your login? The owner-check goes out unencrypted. With a cheap BLE "
                      + "sniffer (e.g. an nRF52840 dongle in Wireshark), capture the official iOS app connecting "
                      + "once, find the frame starting 55 aa 00 30 09, and read the six identity bytes after it.")
                route("Borrow an Android phone once", "iphone.gen1",
                      "Install NAVEE there, sign in, run the pairscooter.jjricks.com helper, and read off the "
                      + "12-char key. One time, then never again.")
            }
        }
        .navigationTitle("Owner key")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func route(_ title: String, _ icon: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.headline)
            Text(body).font(.callout).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 2)
    }
}
