import SwiftUI
import NaveeCore

/// Owner-key entry + scan/connect. The key is the six-byte owner identity (12 hex), obtained by one of the
/// routes in the README (newkey / from user ID / sniffed frame / one-time Android capture).
struct ConnectView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @State private var scanning = false

    var body: some View {
        Form {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 44)).foregroundStyle(.tint)
                    Text("NaveeApp").font(.title2).fontWeight(.semibold)
                    Text("Control your NAVEE scooter").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            Section {
                TextField("12-hex owner identity, e.g. 886B33AF01C2", text: $vm.ownerKeyHex)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
                if let key = vm.ownerKey {
                    Label("Valid key: \(key.hex)", systemImage: "checkmark.circle")
                        .foregroundStyle(.green).font(.footnote)
                } else if !vm.ownerKeyHex.isEmpty {
                    Label("Needs 12 hex digits", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).font(.footnote)
                }
                NavigationLink {
                    OwnerKeyHelpView()
                } label: {
                    Label("How do I get my owner key?", systemImage: "questionmark.circle")
                        .font(.footnote)
                }
            } header: {
                Text("Owner key")
            }

            Section {
                Button {
                    scanning = true
                    vm.startScan()
                } label: {
                    Label(scanning ? "Scanning…" : "Scan for scooters", systemImage: "dot.radiowaves.left.and.right")
                }
                .disabled(vm.ownerKey == nil)
            } footer: {
                Text(vm.status)
            }

            Section {
                Button {
                    vm.startDemo()
                } label: {
                    Label("Try demo mode", systemImage: "play.circle")
                }
            } footer: {
                Text("Explore the full app against a simulated UT5 MAX — no scooter or owner key needed.")
            }

            if vm.bluetoothOff {
                Section {
                    Label("Bluetooth is off or this app isn't allowed to use it. Enable it in Settings.",
                          systemImage: "antenna.radiowaves.left.and.right.slash")
                        .foregroundStyle(.secondary)
                }
            }

            if !vm.discoveries.isEmpty {
                Section("Nearby") {
                    ForEach(vm.discoveries) { d in
                        Button { vm.connect(d) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(d.modelName)
                                    if let ad = d.advertisement {
                                        Text("model \(ad.productID)").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                SignalBars(rssi: d.rssi)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Connect")
    }
}

struct SignalBars: View {
    let rssi: Int
    var body: some View {
        let level = rssi >= -60 ? 3 : rssi >= -75 ? 2 : 1
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i < level ? Color.accentColor : Color.secondary.opacity(0.3))
                    .frame(width: 4, height: CGFloat(6 + i * 5))
            }
        }
    }
}
