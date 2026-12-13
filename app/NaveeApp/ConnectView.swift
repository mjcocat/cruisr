import SwiftUI
import UIKit
import UniformTypeIdentifiers
import NaveeCore
import NaveeBLE

/// Owner-key entry + scan/connect. The key is the six-byte owner identity (12 hex), obtained by one of the
/// authorized setup routes (Sign in with NAVEE, or Set up as new for a scooter you own).
struct ConnectView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var presence: PresenceService
    @State private var confirmEditKey = false
    @State private var renaming: SavedScooter?
    @State private var newName = ""
    @State private var sharing: SavedScooter?
    @State private var addingShared = false
    @EnvironmentObject private var lock: AppLock
    @Environment(\.scenePhase) private var scenePhase
    /// The full owner key is on screen (hidden again after 30 seconds, or when leaving the screen).
    @State private var keyShown = false
    @State private var keyCopied = false
    @State private var keyHide: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                VStack(spacing: 10) {
                    Image("CruisrMark")
                        .resizable().scaledToFit()
                        .frame(width: 76, height: 76)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .strokeBorder(Theme.outline.opacity(0.6)))
                    Text("Cruisr").font(.title2).fontWeight(.semibold)
                    Text("Control your NAVEE scooter").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }

            // While this iPhone holds on to a scooter it isn't connected to, nobody else can connect to it. Say so
            // first, with a way to let go (handing a scooter to someone in the family).
            if let s = vm.waitingScooter {
                let mine = s.serial == vm.myScooterSerial
                Section {
                    Button(role: .destructive) { vm.cancelReconnect() } label: {
                        Label(mine ? "Stop for now" : "Stop, so someone else can connect",
                              systemImage: "person.line.dotted.person")
                    }
                } header: {
                    Text("Waiting for \(s.name)")
                } footer: {
                    if mine {
                        Text("Your scooter: this iPhone connects as soon as it's on, in range and free. If someone else's phone has it, as soon as they let it go. Stop for now keeps it off until you tap it.")
                    } else {
                        Text("A scooter connects to one phone at a time. This iPhone takes \(s.name) back as soon as it's free and in range, until you stop it.")
                    }
                }
            }

            if let name = vm.letGoName {
                Section {
                    HStack(alignment: .top) {
                        Label("Disconnected from \(name). Someone else can connect to it now; this iPhone won't reconnect until you tap it below.",
                              systemImage: "person.line.dotted.person")
                            .font(.callout)
                        Spacer()
                        Button { vm.letGoName = nil } label: { Image(systemName: "xmark") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                            .accessibilityLabel("Dismiss")
                    }
                }
            }

            // The owner key is set up once: at the top for a first-time setup (or while changing it), at the bottom
            // once there are scooters to connect to. Someone with only shared scooters doesn't need one at all.
            if ownerKeyAtTop { ownerKeySection }

            if !vm.savedScooters.isEmpty {
                Section {
                    ForEach(vm.savedScooters) { s in
                        Button {
                            if vm.reconnectingSerial == s.serial { vm.cancelReconnect() } else { vm.reconnect(s) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(s.name)
                                    Text((s.name == ModelCatalog.name(for: s.modelID)
                                          ? "Serial ending \(String(s.serial.suffix(4)))"
                                          : "\(ModelCatalog.name(for: s.modelID)) · serial ending \(String(s.serial.suffix(4)))")
                                         + (s.shared ? " · shared with you" : ""))
                                        .font(.caption).foregroundStyle(.secondary)
                                    if s.serial == vm.myScooterSerial {
                                        Label("My scooter · connects by itself", systemImage: "star.fill")
                                            .font(.caption).foregroundStyle(Theme.accentText)
                                    }
                                    if let line = presenceLine(s) {
                                        Label(line.text, systemImage: line.live ? "iphone.radiowaves.left.and.right" : "iphone")
                                            .font(.caption)
                                            .foregroundStyle(line.live ? Theme.orange : Theme.muted)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                    if vm.reconnectingSerial == s.serial {
                                        Text(vm.reconnectHint ?? String(localized: "Connecting… tap again to stop"))
                                            .font(.caption).foregroundStyle(Theme.accentText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                Spacer()
                                Button { newName = s.name; renaming = s } label: {
                                    Image(systemName: "pencil").foregroundStyle(Theme.muted)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Rename \(s.name)")
                                if vm.reconnectingSerial == s.serial {
                                    ProgressView()
                                } else {
                                    Image(systemName: "arrow.clockwise.circle").foregroundStyle(.tint)
                                }
                            }
                        }
                        .disabled(vm.key(for: s) == nil)
                        .swipeActions {
                            Button("Forget", role: .destructive) { vm.forget(s) }
                            Button("Rename") { newName = s.name; renaming = s }.tint(Theme.blue)
                            if s.serial != vm.myScooterSerial {
                                Button("My scooter") { vm.setMyScooter(s) }.tint(Theme.orange)
                            }
                            if vm.canShare(s) { Button("Share") { sharing = s }.tint(Theme.accent) }
                        }
                        .contextMenu {
                            Button { newName = s.name; renaming = s } label: { Label("Rename", systemImage: "pencil") }
                            if s.serial == vm.myScooterSerial {
                                Button { vm.setMyScooter(nil) } label: { Label("Not my scooter", systemImage: "star.slash") }
                            } else {
                                Button { vm.setMyScooter(s) } label: { Label("Make this my scooter", systemImage: "star") }
                            }
                            if vm.canShare(s) {
                                Button { sharing = s } label: { Label("Share with family…", systemImage: "person.2") }
                            }
                            if vm.reconnectingSerial == s.serial {
                                Button { vm.cancelReconnect() } label: {
                                    Label("Stop connecting", systemImage: "xmark.circle")
                                }
                            }
                            Button(role: .destructive) { vm.forget(s) } label: { Label("Forget", systemImage: "trash") }
                        }
                    }
                } header: {
                    Text("Your scooters")
                } footer: {
                    Text(vm.myScooterSerial == nil
                         ? "Tap a scooter to connect. Long-press one and choose Make this my scooter, and this iPhone connects to it by itself whenever it's in range. A saved scooter must show the same serial after connecting, or nothing is sent."
                         : "Your scooter (★) connects by itself whenever it's in range; the others when you tap them. A saved scooter must show the same serial after connecting, or nothing is sent.")
                }
            }

            // Everyday first (your scooters, then your rides); finding, adding and demo below.
            if !rideStore.summaries.isEmpty {
                Section {
                    NavigationLink { RidesListView() } label: {
                        HStack {
                            Label("Your rides", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                            Spacer()
                            Text("\(rideStore.summaries.count)").foregroundStyle(Theme.muted)
                        }
                    }
                }
            }

            // Plan a ride without the scooter connected (uses its last reading, or the battery slider).
            Section {
                NavigationLink { NavigateView() } label: {
                    Label("Plan a ride", systemImage: "map")
                }
            }

            if vm.bluetoothOff {
                Section {
                    Label("Bluetooth is off or this app isn't allowed to use it. Enable it in Settings.",
                          systemImage: "antenna.radiowaves.left.and.right.slash")
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Button {
                    if vm.isScanning { vm.stopScan() } else { vm.startScan() }
                } label: {
                    HStack {
                        Label(vm.isScanning ? "Scanning… (tap to stop)" : "Scan for scooters",
                              systemImage: "dot.radiowaves.left.and.right")
                        if vm.isScanning { Spacer(); ProgressView() }
                    }
                }
                .disabled(!vm.hasAnyKey)
            } footer: {
                Text(vm.status)
            }

            // Only scooters that aren't saved yet: saved ones are under "Your scooters" (tap one there), and one
            // this iPhone is still holding would otherwise show up here as well.
            if !nearby.isEmpty {
                Section("Nearby") {
                    ForEach(nearby) { d in
                        Button { vm.connect(d) } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(vm.saved(d)?.name ?? d.modelName)
                                    if vm.saved(d) != nil {
                                        Text(d.alreadyConnected ? "Saved · already connected to this phone" : "Saved")
                                            .font(.caption).foregroundStyle(Theme.ok)
                                    } else if d.alreadyConnected {
                                        Text("Already connected to this phone (the NAVEE app may have it)")
                                            .font(.caption).foregroundStyle(.secondary)
                                    } else if let ad = d.advertisement {
                                        Text("model \(ad.productID) · not saved").font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if !d.alreadyConnected { SignalBars(rssi: d.rssi) }
                            }
                        }
                    }
                }
            }
            Section {
                Button { addingShared = true } label: {
                    Label("Add a shared scooter", systemImage: "person.2.badge.plus")
                }
            } footer: {
                Text("Someone shared their scooter with you? Scan their QR code with the iPhone camera, or paste the link they sent. You don't need an owner key of your own.")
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

            if !ownerKeyAtTop { ownerKeySection }
        }
        .navigationTitle("Connect")
        .onDisappear { keyShown = false; keyHide?.cancel() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { keyShown = false } }
        .sheet(item: $sharing) { s in ShareScooterView(scooter: s) }
        .sheet(isPresented: $addingShared) { AddSharedScooterView() }
        .alert("Is \(vm.powerCheckName ?? "the scooter") switched on?",
               isPresented: Binding(get: { vm.powerCheckName != nil }, set: { if !$0 { vm.powerCheckName = nil } })) {
            Button("Keep trying") { vm.powerCheckName = nil }
            Button("Stop", role: .cancel) { vm.cancelReconnect() }
        } message: {
            if let who = connectedElsewhere {
                Text("It's connected to \(who) right now, and a scooter takes one phone at a time. Ask them to tap Disconnect, and Cruisr connects straight after.")
            } else {
                Text("Cruisr can't reach it. NAVEE scooters switch themselves off after a while; press the power button, and Cruisr connects as soon as it's on. Also check it's nearby and that no other phone is connected to it: the NAVEE app, or the person who shared it with you.")
            }
        }
        .task {
            // Who has each scooter: check now, then every 30 seconds while this screen is up.
            while !Task.isCancelled {
                presence.refresh()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .alert("Rename scooter", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let s = renaming { vm.rename(s, to: newName) }; renaming = nil }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: { Text("Give it a name you'll recognize, like \"Mike's ST3\".") }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink { AppSettingsView() } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("App settings")
            }
        }
        .confirmationDialog("Change the owner key?", isPresented: $confirmEditKey, titleVisibility: .visible) {
            Button("Change owner key", role: .destructive) {
                Task { if await AppLock.authenticate(reason: "Change the owner key") { vm.editingOwnerKey = true } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your saved scooters only accept the current key. A different key won't connect to them unless they were reset or re-added with it.")
        }
        .confirmationDialog(
            "Offer your owner key to this scooter?",
            isPresented: Binding(get: { vm.confirmTarget != nil }, set: { if !$0 { vm.confirmTarget = nil } }),
            titleVisibility: .visible,
            presenting: vm.confirmTarget
        ) { d in
            Button("Connect to \(d.modelName)") { vm.confirmConnect(d) }
            Button("Cancel", role: .cancel) { vm.confirmTarget = nil }
        } message: { d in
            Text("\(d.modelName) isn't one of your saved scooters. If it has no owner yet (new, or released), it will take this key as its owner. Only continue if it's yours and it's the one in front of you.")
        }
    }

    /// The phone the scooter Cruisr is waiting for is connected to, when another phone says so.
    private var connectedElsewhere: String? {
        guard let serial = vm.reconnectingSerial, case .connected(let n)? = presence.status[serial] else { return nil }
        return n.phoneName.isEmpty ? String(localized: "another iPhone") : n.phoneName
    }

    /// "On Emma's iPhone now" / "Last on Emma's iPhone, 12:40 PM", from the other phones' notes.
    private func presenceLine(_ s: SavedScooter) -> (text: String, live: Bool)? {
        guard let st = presence.status[s.serial] else { return nil }
        switch st {
        case .connected(let n):
            let who = n.phoneName.isEmpty ? String(localized: "another iPhone") : n.phoneName
            return (String(localized: "Connected to \(who) since \(n.since.formatted(date: .omitted, time: .shortened))"), true)
        case .last(let n):
            let who = n.phoneName.isEmpty ? String(localized: "another iPhone") : n.phoneName
            let when = n.connected ? n.heartbeat : n.since
            return (String(localized: "Last on \(who), \(when.formatted(.relative(presentation: .named)))"), false)
        }
    }

    private var nearby: [ScooterBLE.Discovery] { vm.discoveries.filter { vm.saved($0) == nil } }

    private var ownerKeyAtTop: Bool {
        !vm.ownerKeyLocked && (vm.savedScooters.isEmpty || vm.editingOwnerKey)
    }

    /// Face ID (or the passcode) first when the app lock is on; straight through when it's off.
    @MainActor private func keyCheckPassed(_ reason: String) async -> Bool {
        guard lock.enabled else { return true }
        return await AppLock.authenticate(reason: reason)
    }

    @MainActor private func revealKey() async {
        guard await keyCheckPassed("Show your owner key") else { return }
        keyShown = true
        keyHide?.cancel()
        keyHide = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if !Task.isCancelled { keyShown = false }
        }
    }

    /// Copies the key for this iPhone only (not Universal Clipboard), and clears it from the clipboard after 2 minutes.
    @MainActor private func copyKey(_ hex: String) async {
        guard await keyCheckPassed("Copy your owner key") else { return }
        UIPasteboard.general.setItems([[UTType.plainText.identifier: hex]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)])
        keyCopied = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            keyCopied = false
        }
    }

    /// Owner key entry, or the locked key once a scooter has accepted it.
    private var ownerKeySection: some View {
        Section {
            if vm.ownerKeyLocked, let key = vm.ownerKey {
                // Set and used to connect: shown read-only so it can't be changed by accident. Showing or copying
                // it asks for Face ID first when the app lock is on.
                HStack {
                    Label {
                        Text(keyShown ? key.hex : "••••••••" + String(key.hex.suffix(4)))
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                    } icon: {
                        Image(systemName: keyShown ? "lock.open" : "lock.fill").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        if keyShown { keyShown = false } else { Task { await revealKey() } }
                    } label: {
                        Image(systemName: keyShown ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel(keyShown ? "Hide owner key" : "Show owner key")
                    Button { Task { await copyKey(key.hex) } } label: {
                        Image(systemName: keyCopied ? "checkmark" : "doc.on.doc")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Copy owner key")
                    Button("Change…") { confirmEditKey = true }
                        .font(.footnote)
                        .buttonStyle(.borderless)
                }
                if keyCopied {
                    Text("Copied. It stays on the clipboard for 2 minutes, on this iPhone only.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                TextField("12-hex owner identity, e.g. 886B33AF01C2", text: $vm.ownerKeyHex)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .font(.system(.body, design: .monospaced))
            }
            if vm.ownerKeyLocked {
                EmptyView()
            } else if let key = vm.ownerKey {
                Label("Valid key: \(key.hex)", systemImage: "checkmark.circle")
                    .foregroundStyle(.green).font(.footnote)
            } else if !vm.ownerKeyHex.isEmpty {
                Label("Needs 12 hex digits", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange).font(.footnote)
            }
            NavigationLink {
                OwnerKeyHelpView()
            } label: {
                Label("Get my owner key", systemImage: "key")
                    .font(.footnote)
            }
        } header: {
            Text("Owner key")
        } footer: {
            if vm.ownerKeyLocked {
                Text("Locked because your scooter accepts this key. You'd only change it after a factory reset or re-adding the scooter in the NAVEE app.")
            } else if !vm.savedScooters.isEmpty && vm.savedScooters.allSatisfy(\.shared) {
                Text("Only for scooters you own. Scooters shared with you use the key that came with them.")
            }
        }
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
