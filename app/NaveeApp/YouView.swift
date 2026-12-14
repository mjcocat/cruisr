import SwiftUI
import NaveeCore

/// Everything you set rather than look at: the connected scooter's settings as tiles grouped by intent, your
/// scooters, app settings, and (out of the way at the bottom) releasing the scooter.
struct YouView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var router: TabRouter
    @EnvironmentObject var maintenance: MaintenanceStore
    @ObservedObject private var diagnostics = DiagnosticsStore.shared
    @State private var sharing: SavedScooter?
    @State private var renaming: SavedScooter?
    @State private var newName = ""
    @State private var addingScooter = false
    @State private var addingShared = false

    private var r: Readings { vm.readings }
    private var connected: Bool { vm.isReady }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                scooterSection
                scootersSection
                appSection
                releaseSection
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(Theme.bg)
        .navigationTitle("You")
        .sheet(item: $sharing) { s in ShareScooterView(scooter: s) }
        .sheet(isPresented: $addingShared) { AddSharedScooterView() }
        .alert("Add a scooter", isPresented: $addingScooter) {
            Button("Disconnect and look") { vm.disconnectByPerson(); router.tab = .scooter }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A scooter talks to one phone at a time, so Cruisr disconnects from \(vm.displayName) and shows nearby scooters. Switch the new one on and tap it under Nearby. \(vm.displayName) stays saved.")
        }
        .alert("Rename scooter", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") { if let s = renaming { vm.rename(s, to: newName) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted).textCase(.uppercase)
    }

    private func card(_ radius: CGFloat = 18) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.outline.opacity(0.7)))
    }

    // MARK: Connected scooter

    private var dueCount: Int {
        guard !vm.isDemo, let s = r.serial else { return 0 }
        return maintenance.dueCount(for: Session.normalizedSerial(s), odometerKm: r.odometerKm)
    }

    @ViewBuilder private var scooterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(connected ? vm.displayName : String(localized: "Scooter"))
            if connected {
                VStack(spacing: 0) {
                    if !vm.isDemo {
                        row(dueCount > 0 ? "Maintenance · \(dueCount) due" : "Maintenance", symbol: "wrench.and.screwdriver") { MaintenanceView() }
                    }
                    if !vm.isDemo { Divider().overlay(Theme.outline) }
                    row("Battery and charging", symbol: "battery.75percent") { BatteryView() }
                    Divider().overlay(Theme.outline)
                    row("All readings", symbol: "list.bullet.rectangle") { DetailView() }
                    if let s = vm.currentSaved, vm.canShare(s) {
                        Divider().overlay(Theme.outline)
                        Button { sharing = s } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2").foregroundStyle(Theme.accentText).frame(width: 24)
                                Text("Share with family").foregroundStyle(Theme.text)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).frame(minHeight: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .background(card())
            } else {
                Button { router.tab = .scooter } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(Theme.accentText)
                        Text("Connect to a scooter to see its maintenance and battery.").foregroundStyle(Theme.text)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
                    }
                    .padding(16)
                    .background(card())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Your scooters

    @ViewBuilder private var scootersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "Your scooters"))
            VStack(spacing: 0) {
                ForEach(Array(vm.savedScooters.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { Divider().overlay(Theme.outline) }
                    scooterRow(s)
                }
                if !vm.savedScooters.isEmpty { Divider().overlay(Theme.outline) }
                addRow("Add a scooter", symbol: "plus.circle") {
                    if connected, !vm.isDemo { addingScooter = true } else { router.tab = .scooter }
                }
                Divider().overlay(Theme.outline)
                addRow("Add a shared scooter", symbol: "person.2.badge.plus") { addingShared = true }
            }
            .background(card())
        }
    }

    private func addRow(_ title: LocalizedStringKey, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .foregroundStyle(Theme.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 12)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func scooterRow(_ s: SavedScooter) -> some View {
        let isCurrent = connected && vm.currentSaved?.serial == s.serial
        let pct = isCurrent ? r.batteryPercent.map(String.init) ?? "" : nav.lastKnownPacks[s.serial].map { "\(Int($0.percent.rounded()))" } ?? ""
        let key = [s.serial, s.name, "\(isCurrent)", vm.myScooterSerial ?? "", "\(vm.canShare(s))", pct,
                   scooterDetail(s, current: isCurrent)].joined(separator: "|")
        // Frozen: this screen redraws on every status frame, which made an open menu flash.
        return Frozen(key: key) {
        Menu {
            if !isCurrent {
                Button {
                    if connected { vm.switchTo(s) } else { vm.reconnect(s) }
                    router.tab = .scooter
                } label: { Label("Connect", systemImage: "antenna.radiowaves.left.and.right") }
            }
            Button { newName = s.name; renaming = s } label: { Label("Rename", systemImage: "pencil") }
            if s.serial != vm.myScooterSerial {
                Button { vm.setMyScooter(s) } label: { Label("Make this my scooter", systemImage: "star") }
            } else {
                Button { vm.setMyScooter(nil) } label: { Label("Not my scooter", systemImage: "star.slash") }
            }
            if vm.canShare(s) {
                Button { sharing = s } label: { Label("Share with family…", systemImage: "person.2") }
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name + (s.serial == vm.myScooterSerial ? " ★" : "")).fontWeight(.semibold).foregroundStyle(Theme.text)
                    Text(scooterDetail(s, current: isCurrent)).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if isCurrent, let p = r.batteryPercent {
                    Text("\(p)%").font(.subheadline).foregroundStyle(Theme.ok)
                } else if let k = nav.lastKnownPacks[s.serial] {
                    Text("\(Int(k.percent.rounded()))%").font(.subheadline).foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        }
        .equatable()
    }

    private func scooterDetail(_ s: SavedScooter, current: Bool) -> String {
        var parts: [String] = []
        let model = ModelCatalog.name(for: s.modelID)
        if model != s.name { parts.append(model) }
        if current { parts.append(String(localized: "connected")) }
        else if let k = nav.lastKnownPacks[s.serial] {
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
            parts.append(String(localized: "seen ") + f.localizedString(for: k.date, relativeTo: Date()))
        }
        if s.shared { parts.append(String(localized: "shared with you")) }
        return parts.joined(separator: " · ")
    }

    // MARK: App

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(String(localized: "App"))
            VStack(spacing: 0) {
                row("Security", symbol: "lock.shield") { SecurityView() }
                Divider().overlay(Theme.outline)
                row("App settings", symbol: "gearshape") { AppSettingsView() }
                Divider().overlay(Theme.outline)
                row("Cruisr Intelligence", symbol: "sparkles") { IntelligenceView() }
                Divider().overlay(Theme.outline)
                row(diagnostics.unsentCount > 0 ? "Crash reports · \(diagnostics.unsentCount) new" : "Crash reports",
                    symbol: "ant") { DiagnosticsView() }
                Divider().overlay(Theme.outline)
                row("Contact us", symbol: "envelope") { ContactView() }
                if TestFlightBuild.isActive, connected, !vm.isDemo {
                    Divider().overlay(Theme.outline)
                    row("Help test this model", symbol: "checklist") { ModelCheckView() }
                }
            }
            .background(card())
        }
    }

    private func row<D: View>(_ title: String, symbol: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.accentText).frame(width: 24)
                Text(LocalizedStringKey(title)).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
            }
            .padding(.horizontal, 16).frame(minHeight: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Release

    @ViewBuilder private var releaseSection: some View {
        // A shared scooter can't be released from here: that would take it away from its owner.
        if connected, !vm.isDemo, vm.currentSaved?.shared != true {
            VStack(alignment: .leading, spacing: 6) {
                NavigationLink { ReleaseView() } label: {
                    Text("Release this scooter…")
                        .fontWeight(.semibold)
                        .foregroundStyle(Theme.danger)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.danger.opacity(0.4)))
                }
                .buttonStyle(.plain)
                Text("Hands the scooter back so the NAVEE app (or a new key) can own it.")
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.top, 8)
        }
    }
}
