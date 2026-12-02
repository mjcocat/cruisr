import SwiftUI
import NaveeCore

/// Explains the owner key and the four Android-free ways to get it. The owner key is six bytes (12 hex) that
/// the scooter accepts as its owner — your NAVEE account's user ID with an 0x88 marker. Daily use needs no
/// account or server once you have it.
struct OwnerKeyHelpView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                Text("The owner key is six bytes (12 hex digits) your scooter accepts as its owner. It's your "
                     + "NAVEE account's user ID with an 88 marker. You need it once; after that, connecting "
                     + "needs no account or internet.")
                    .font(.callout)
            }

            Section("Ways to get it without Android") {
                route("Make a new key", "square.and.pencil",
                      "If the scooter has never been added to the NAVEE app (or you remove it there first), it "
                      + "adopts the first key it's offered. Tap Generate below. Cleanest route — only tested on a UT5 MAX.")
                route("From your account user ID", "number",
                      "The key is your NAVEE account's numeric user ID in six bytes with an 88 marker. If you can "
                      + "find that number, it reconstructs the key directly.")
                route("Sniff it over Bluetooth", "dot.radiowaves.left.and.right",
                      "The owner-check goes out unencrypted. With a cheap BLE sniffer (e.g. an nRF52840 dongle in "
                      + "Wireshark), capture the official iOS NAVEE app connecting once, find the frame starting "
                      + "55 aa 00 30 09, and paste its identity bytes. No Android at all.")
                route("Borrow an Android phone once", "iphone.gen1",
                      "Install NAVEE, sign in, run the pairscooter.jjricks.com helper, and read off the 12-char key. "
                      + "One time, then never again.")
            }

            Section {
                Button {
                    vm.ownerKeyHex = OwnerKey.generate().hex
                    dismiss()
                } label: {
                    Label("Generate a new key", systemImage: "sparkles")
                }
            } footer: {
                Text("Use this only for a scooter that isn't currently bound in the NAVEE app.")
            }
        }
        .navigationTitle("Owner key")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func route(_ title: String, _ icon: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: icon).font(.headline)
            Text(body).font(.callout).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
