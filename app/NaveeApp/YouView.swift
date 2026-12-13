import SwiftUI
import NaveeCore

/// Everything you set rather than look at: the connected scooter's settings as tiles grouped by intent, your
/// scooters, app settings, and (out of the way at the bottom) releasing the scooter.
struct YouView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var router: TabRouter
    @EnvironmentObject var maintenance: MaintenanceStore
    @State private var sharing: SavedScooter?
    @State private var renaming: SavedScooter?
    @State private var newName = ""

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
            sectionTitle(connected ? vm.displayName : String(localized: "Scooter settings"))
            if connected {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    NavigationLink { SettingsControlView() } label: {
                        Tile(symbol: "gauge.with.dots.needle.67percent", tint: Theme.accentText,
                             title: "How it rides", detail: "Speed, start, cruise, lights")
                    }
                    NavigationLink { FindMyInfoView() } label: {
                        Tile(symbol: "lock.shield", tint: Theme.blue, title: "Security", detail: "PIN, proximity, Find My")
                    }
                    if !vm.isDemo {
                        NavigationLink { MaintenanceView() } label: {
                            Tile(symbol: "wrench.and.screwdriver", tint: dueCount > 0 ? Theme.orange : Theme.accentText,
                                 title: "Maintenance",
                                 detail: dueCount > 0 ? (dueCount == 1 ? "1 check due" : "\(dueCount) checks due") : "All checks up to date")
                        }
                    }
                    NavigationLink { BatteryView() } label: {
                        Tile(symbol: "battery.75percent", tint: Theme.ok, title: "Battery", detail: "Health, cycles, charging")
                    }
                    NavigationLink { DetailView() } label: {
                        Tile(symbol: "list.bullet.rectangle", tint: Theme.blue, title: "All readings", detail: "Everything it reports")
                    }
                    if let s = vm.currentSaved, vm.canShare(s) {
                        Button { sharing = s } label: {
                            Tile(symbol: "person.2", tint: Theme.accentText, title: "Share", detail: "Give family their own key")
                        }
                    }
                }
                .buttonStyle(.plain)
            } else {
                Button { router.tab = .scooter } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(Theme.accentText)
                        Text("Connect to a scooter to change its settings.").foregroundStyle(Theme.text)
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
        if !vm.savedScooters.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle(String(localized: "Your scooters"))
                VStack(spacing: 0) {
                    ForEach(Array(vm.savedScooters.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Divider().overlay(Theme.outline) }
                        scooterRow(s)
                    }
                }
                .background(card())
            }
        }
    }

    private func scooterRow(_ s: SavedScooter) -> some View {
        let isCurrent = connected && vm.currentSaved?.serial == s.serial
        return Menu {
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
                row("App settings", symbol: "gearshape") { AppSettingsView() }
                Divider().overlay(Theme.outline)
                row("Cruisr Intelligence", symbol: "sparkles") { IntelligenceView() }
                if TestFlightBuild.isActive, connected, !vm.isDemo {
                    Divider().overlay(Theme.outline)
                    row("Help test this model", symbol: "checklist") { ModelCheckView() }
                }
            }
            .background(card())
        }
    }

    private func row<D: View>(_ title: LocalizedStringKey, symbol: String, @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.accentText).frame(width: 24)
                Text(title).foregroundStyle(Theme.text)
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

/// A settings tile: icon, title, one line of what's inside.
struct Tile: View {
    var symbol: String
    var tint: Color
    var title: LocalizedStringKey
    var detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.opacity(0.15)))
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
            Text(detail).font(.caption).foregroundStyle(Theme.muted).lineLimit(2).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Theme.surface)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.outline.opacity(0.7)))
        )
        .contentShape(Rectangle())
    }
}
