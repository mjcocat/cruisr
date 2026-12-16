import SwiftUI
import MapKit
@preconcurrency import NaveeCore

/// Which tab is showing; cards on one tab can send you to another (the range card opens Map).
@MainActor
final class TabRouter: ObservableObject {
    enum Tab: Hashable { case scooter, map, rides, settings, you }
    @Published var tab: Tab = .scooter
}

/// The app's frame: Scooter, Map, Rides and You. Map and Rides work with no scooter connected; the Scooter tab
/// is the dashboard when connected and the connect screen when not.
struct MainTabView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var router: TabRouter

    var body: some View {
        TabView(selection: $router.tab) {
            NavigationStack {
                if vm.isReady { ScooterDashboard() } else { ConnectView() }
            }
            .tabItem { Label("Scooter", systemImage: "scooter") }
            .tag(TabRouter.Tab.scooter)

            NavigationStack { NavigateView() }
                .tabItem { Label("Map", systemImage: "map") }
                .tag(TabRouter.Tab.map)

            NavigationStack {
                RidesListView()
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            NavigationLink { RideView() } label: { Label("Ride screen", systemImage: "speedometer") }
                        }
                    }
            }
            .tabItem { Label("Rides", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
            .tag(TabRouter.Tab.rides)

            NavigationStack {
                if vm.isReady { SettingsControlView() } else { SettingsDisconnectedView() }
            }
            .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }
            .tag(TabRouter.Tab.settings)

            NavigationStack { YouView() }
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(TabRouter.Tab.you)
        }
    }
}

/// The Settings tab with no scooter connected.
struct SettingsDisconnectedView: View {
    @EnvironmentObject var router: TabRouter
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "slider.horizontal.3").font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text("Connect to change settings").font(.title3.weight(.semibold))
            Text("Top speed, start speed, cruise control, lights and the rest are read from the scooter and changed on it, so it needs to be connected.")
                .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Button { router.tab = .scooter } label: { Text("Connect").fontWeight(.semibold).frame(maxWidth: 220) }
                .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.bg)
        .navigationTitle("Settings")
    }
}

// MARK: - Home screen cards

/// The cards on the Scooter tab. Battery ring and slide to lock are always there; everything below is the
/// rider's pick, in their order (stored as a comma list in "home.cards").
enum HomeCard: String, CaseIterable, Identifiable {
    case range, lastRide, battery, maintenance, settings, security, readings, insight, rideScreen

    var id: String { rawValue }

    var title: LocalizedStringKey {
        switch self {
        case .range: return "Where can you go (range map)"
        case .lastRide: return "Last ride"
        case .battery: return "Battery"
        case .maintenance: return "Maintenance"
        case .settings: return "Settings"
        case .security: return "Security"
        case .readings: return "All readings"
        case .insight: return "Cruisr Intelligence"
        case .rideScreen: return "Ride screen"
        }
    }

    var symbol: String {
        switch self {
        case .range: return "map"
        case .lastRide: return "point.topleft.down.to.point.bottomright.curvepath"
        case .battery: return "battery.75percent"
        case .maintenance: return "wrench.and.screwdriver"
        case .settings: return "slider.horizontal.3"
        case .security: return "lock.shield"
        case .readings: return "list.bullet.rectangle"
        case .insight: return "sparkles"
        case .rideScreen: return "speedometer"
        }
    }

    /// Half-width cards sit two to a row.
    var isSmall: Bool {
        switch self { case .lastRide, .battery, .maintenance, .settings, .security, .readings: return true; default: return false }
    }

    /// A clean home screen to start: battery and slide to lock only, until the rider adds cards.
    static let defaults: [HomeCard] = []
    static var defaultRaw: String { defaults.map(\.rawValue).joined(separator: ",") }

    static func parse(_ raw: String) -> [HomeCard] {
        var seen = Set<HomeCard>()
        return raw.split(separator: ",").compactMap { HomeCard(rawValue: String($0)) }.filter { seen.insert($0).inserted }
    }

    static func raw(_ cards: [HomeCard]) -> String { cards.map(\.rawValue).joined(separator: ",") }

    /// Lay the cards out in rows: two small cards in a row share it; anything else gets a row to itself.
    static func rows(_ cards: [HomeCard]) -> [[HomeCard]] {
        var out: [[HomeCard]] = []
        var i = 0
        while i < cards.count {
            if cards[i].isSmall, i + 1 < cards.count, cards[i + 1].isSmall {
                out.append([cards[i], cards[i + 1]]); i += 2
            } else {
                out.append([cards[i]]); i += 1
            }
        }
        return out
    }
}

/// Pick and order the home screen's cards.
struct HomeCardEditor: View {
    @Binding var raw: String
    @Environment(\.dismiss) private var dismiss

    private var shown: [HomeCard] { HomeCard.parse(raw) }
    private var hidden: [HomeCard] { HomeCard.allCases.filter { !shown.contains($0) } }

    var body: some View {
        List {
            Section {
                ForEach(shown) { c in
                    Label(c.title, systemImage: c.symbol)
                }
                .onMove { from, to in
                    var list = shown
                    list.move(fromOffsets: from, toOffset: to)
                    raw = HomeCard.raw(list)
                }
                .onDelete { idx in
                    var list = shown
                    list.remove(atOffsets: idx)
                    raw = HomeCard.raw(list)
                }
            } header: {
                Text("On your home screen")
            } footer: {
                Text("Drag to reorder. Small cards sit two to a row. The battery and slide to lock are always at the top.")
            }
            if !hidden.isEmpty {
                Section("More cards") {
                    ForEach(hidden) { c in
                        Button { raw = HomeCard.raw(shown + [c]) } label: {
                            HStack {
                                Label(c.title, systemImage: c.symbol).foregroundStyle(Theme.text)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(Theme.ok)
                            }
                        }
                    }
                }
            }
            Section {
                Button("Reset to default") { raw = HomeCard.defaultRaw }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Home screen")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
}

// MARK: - Scooter tab (connected)

/// The connected scooter at a glance: battery and range, slide to lock, where you can go, your last ride and
/// what needs attention. Settings live in the You tab.
struct ScooterDashboard: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var router: TabRouter
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore
    @State private var sharing: SavedScooter?
    @State private var renaming = false
    @State private var newName = ""
    @State private var showReadings = false
    @State private var pulse = false
    @State private var editingHome = false
    @State private var addingScooter = false
    @State private var addingShared = false
    @State private var pickingDemoModel = false
    @AppStorage("home.cards") private var homeCardsRaw = HomeCard.defaultRaw

    private var r: Readings { vm.readings }
    private var metric: Bool { vm.useMetric }
    private var charging: Bool { (r.chargingStateRaw ?? 0) != 0 || (r.current ?? 0) < -0.05 }
    private var unlocked: Bool { r.locked == false }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                header
                heroCard
                SlideToLock(locked: r.locked) { vm.setLocked(!(r.locked ?? false)) }
                if let m = vm.changeMessage {
                    Text(m).font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                }
                if vm.isDemo { demoCard }
                // The cards you chose (Edit home screen), small ones paired side by side.
                ForEach(HomeCard.rows(homeCards), id: \.self) { row in
                    if row.count == 2 {
                        HStack(alignment: .top, spacing: 12) {
                            cardView(row[0])
                            cardView(row[1])
                        }
                    } else {
                        cardView(row[0])
                    }
                }
                Button { editingHome = true } label: {
                    Label(homeCards.isEmpty ? "Add cards to your home screen" : "Edit home screen",
                          systemImage: homeCards.isEmpty ? "plus.square.on.square" : "square.grid.2x2")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showReadings) { DetailView() }
        // The range check asks Apple Maps for ~24-48 routes, so only run it here when the range card is shown.
        .onAppear { if homeCards.contains(.range) { nav.requestLocation(for: "home"); nav.loadReach() } }
        .onChange(of: homeCardsRaw) {
            if homeCards.contains(.range) { nav.requestLocation(for: "home"); nav.loadReach() }
            else { nav.stopLocationIfIdle(for: "home") }
        }
        .onDisappear { nav.stopLocationIfIdle(for: "home") }
        .onChange(of: r.batteryPercent) { if homeCards.contains(.range) { nav.recomputeReach() } }
        .onChange(of: r.locked) { old, new in
            // Unlocking wakes the dashboard up: the battery ring gives a little bounce.
            guard old == true, new == false else { return }
            withAnimation(.spring(response: 0.22, dampingFraction: 0.45)) { pulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) { pulse = false }
            }
        }
        .sheet(isPresented: $addingShared) { AddSharedScooterView() }
        .sheet(isPresented: $pickingDemoModel) { DemoModelPicker() }
        .alert("Add a scooter", isPresented: $addingScooter) {
            Button("Disconnect and look") { vm.disconnectByPerson() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("A scooter talks to one phone at a time, so Cruisr disconnects from \(vm.displayName) and shows nearby scooters. Switch the new one on and tap it under Nearby. \(vm.displayName) stays saved.")
        }
        .alert("Rename scooter", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { if let s = vm.currentSaved { vm.rename(s, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.currentSaved?.shared == true ? "Only on this iPhone. Leave it empty to use the owner's name again."
                                                 : "Phones you've shared it with see the new name too.")
        }
        .sheet(item: $sharing) { s in ShareScooterView(scooter: s) }
        .sheet(isPresented: $editingHome) { NavigationStack { HomeCardEditor(raw: $homeCardsRaw) } }
    }

    private var homeCards: [HomeCard] { HomeCard.parse(homeCardsRaw) }

    @ViewBuilder private func cardView(_ c: HomeCard) -> some View {
        switch c {
        case .range: rangeCard
        case .lastRide: lastRideCard
        case .battery:
            NavigationLink { BatteryView() } label: {
                smallCard(symbol: charging ? "battery.100percent.bolt" : "battery.75percent", tint: Theme.ok, caption: "Battery",
                          title: charging ? "Charging" : (r.batteryHealthPercent.map { "Health \($0)%" } ?? "Health and charging"))
            }
            .buttonStyle(.plain)
        case .maintenance:
            NavigationLink { MaintenanceView() } label: {
                smallCard(symbol: "wrench.and.screwdriver.fill", tint: dueCount > 0 ? Theme.orange : Theme.accentText, caption: "Maintenance",
                          title: dueCount == 0 ? "All checks done" : (dueCount == 1 ? "1 check due" : "\(dueCount) checks due"))
            }
            .buttonStyle(.plain)
        case .settings:
            Button { router.tab = .settings } label: {
                smallCard(symbol: "slider.horizontal.3", tint: Theme.blue, caption: "Settings", title: "Speed, lights, more")
            }
            .buttonStyle(.plain)
        case .security:
            NavigationLink { SecurityView() } label: {
                smallCard(symbol: "lock.shield.fill", tint: Theme.blue, caption: "Security", title: "App lock, PIN, Find My")
            }
            .buttonStyle(.plain)
        case .insight:
            HomeInsightCard()
                .buttonStyle(.plain)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(card(20))
        case .rideScreen:
            NavigationLink { RideView() } label: {
                HStack {
                    Label("Ride screen", systemImage: "speedometer").fontWeight(.semibold)
                    Spacer()
                    if recorder.isRecording {
                        HStack(spacing: 5) {
                            Circle().fill(recorder.state == .paused ? Theme.orange : Theme.danger).frame(width: 8, height: 8)
                            Text(recorder.state == .paused ? "Paused" : "Recording")
                        }
                        .font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
                }
                .padding(16)
                .background(card(18))
            }
            .buttonStyle(.plain)
        case .readings:
            NavigationLink { DetailView() } label: {
                smallCard(symbol: "list.bullet.rectangle", tint: Theme.blue, caption: "Readings", title: "Everything it reports")
            }
            .buttonStyle(.plain)
        }
    }

    private func card(_ radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Theme.surface)
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.outline.opacity(0.7)))
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "scooter")
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .background(card(14))
            VStack(alignment: .leading, spacing: 2) {
                if !vm.isDemo, vm.savedScooters.count > 1 {
                    HStack(spacing: 6) {
                        Text(vm.displayName).font(.title2.weight(.bold)).lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(Theme.text)
                    .overlay(StaticMenu(sections: [switchItems], key: switchItems.map(\.title).joined(separator: "|"),
                                        accessibilityLabel: String(localized: "\(vm.displayName). Switch scooter")))
                } else {
                    Text(vm.displayName).font(.title2.weight(.bold)).lineLimit(1)
                }
                HStack(spacing: 5) {
                    Image(systemName: unlocked ? "lock.open.fill" : "lock.fill").font(.caption2)
                    Text(statusLine).lineLimit(1)
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(r.locked == nil ? Theme.muted : (unlocked ? Theme.ok : Theme.danger))
                .animation(.easeInOut(duration: 0.3), value: unlocked)
            }
            Spacer(minLength: 0)
            // A UIKit menu: SwiftUI's rebuilt itself on every status frame while open, which made its text flash.
            Image(systemName: "ellipsis")
                .font(.body.weight(.bold))
                .foregroundStyle(Theme.text)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Theme.surface).overlay(Circle().strokeBorder(Theme.outline.opacity(0.7))))
                .overlay(StaticMenu(sections: optionSections,
                                    key: optionSections.map { $0.map(\.title).joined(separator: ",") }.joined(separator: "|"),
                                    accessibilityLabel: String(localized: "Scooter options")))
        }
    }

    private var switchItems: [StaticMenu.Item] {
        vm.savedScooters.filter { $0.serial != vm.currentSaved?.serial }.map { s in
            StaticMenu.Item(title: String(localized: "Switch to \(s.name)"), symbol: "arrow.left.arrow.right") { vm.switchTo(s) }
        }
    }

    private var optionSections: [[StaticMenu.Item]] {
        var top: [StaticMenu.Item] = []
        if let s = vm.currentSaved {
            top.append(.init(title: String(localized: "Rename"), symbol: "pencil") { newName = s.name; renaming = true })
            if vm.canShare(s) {
                top.append(.init(title: String(localized: "Share with family"), symbol: "person.2") { sharing = s })
            }
        }
        top.append(.init(title: String(localized: "All readings"), symbol: "list.bullet") { showReadings = true })
        var out = [top]
        if !vm.isDemo {
            out.append([
                .init(title: String(localized: "Add a scooter"), symbol: "plus") { addingScooter = true },
                .init(title: String(localized: "Add a shared scooter"), symbol: "person.2.badge.plus") { addingShared = true },
            ])
        }
        out.append([.init(title: vm.isDemo ? String(localized: "Exit demo") : String(localized: "Disconnect"),
                          symbol: "xmark.circle", destructive: !vm.isDemo) { vm.disconnectByPerson() }])
        return out
    }

    private var statusLine: String {
        var parts: [String] = []
        if vm.isDemo { parts.append(String(localized: "Demo")) }
        switch r.locked {
        case .some(true): parts.append(String(localized: "Locked"))
        case .some(false): parts.append(String(localized: "Unlocked, ready to ride"))
        case nil: parts.append(String(localized: "Connected"))
        }
        if let mode = r.drivingModeRaw {
            parts.append(DriveMode.label(productID: ModelCatalog.driveModeProduct(for: vm.advertisedID), code: mode))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Battery

    private var heroCard: some View {
        HStack(spacing: 18) {
            BatteryGauge(percent: r.batteryPercent, charging: charging, subtitle: nil, size: 140)
                .scaleEffect(pulse ? 1.07 : 1)
            VStack(alignment: .leading, spacing: 10) {
                if charging {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Charging").font(.title2.weight(.bold)).foregroundStyle(Theme.ok)
                        if let m = charges.minutesToFull(r) {
                            let limit = r.chargeLimitPercent ?? 0
                            Text("\(ChargeAnalysis.formatMinutes(m)) to \(limit > 0 ? limit : 100)%")
                                .font(.subheadline).foregroundStyle(Theme.muted)
                        }
                    }
                } else if let km = r.remainingRangeKm {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("EST. RANGE").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.muted)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(Int(Units.distanceValue(km, metric: metric).rounded()))")
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                            Text(Units.distanceUnit(metric)).font(.headline).foregroundStyle(Theme.muted)
                        }
                    }
                }
                stats
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(card(26))
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Theme.ok.opacity(unlocked ? 0.75 : 0), lineWidth: 2)
        )
        .shadow(color: Theme.ok.opacity(unlocked ? 0.28 : 0), radius: 18)
        .animation(.easeInOut(duration: 0.5), value: unlocked)
    }

    /// Quiet label/value rows under the range: odometer, pack temperature, health, and speed while moving.
    private var stats: some View {
        let rows: [(String, String)] = [
            r.speedKmh.flatMap { $0 > 0.5 ? Units.speed($0, metric: metric, decimals: 0) : nil }.map { ("Speed", $0) },
            r.odometerKm.map { km in
                ("Odometer", "\(Int(Units.distanceValue(km, metric: metric).rounded()).formatted()) \(Units.distanceUnit(metric))")
            },
            r.temperature.map { ("Pack", metric ? "\(Int($0.rounded()))°C" : "\(Int(($0 * 9 / 5 + 32).rounded()))°F") },
            r.batteryHealthPercent.map { ("Health", "\($0)%") },
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 5) {
            ForEach(rows, id: \.0) { label, value in
                HStack(spacing: 8) {
                    Text(LocalizedStringKey(label)).foregroundStyle(Theme.muted)
                    Spacer(minLength: 4)
                    Text(value).monospacedDigit().foregroundStyle(Theme.text)
                }
                .font(.subheadline)
            }
        }
        .frame(maxWidth: 190)
    }

    // MARK: Demo

    private var demoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { pickingDemoModel = true } label: {
                HStack {
                    Text("Model").foregroundStyle(Theme.text)
                    Spacer()
                    Text(vm.modelName).foregroundStyle(Theme.muted)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.dim)
                }
            }
            .buttonStyle(.plain)
            Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
            Toggle("Charging", isOn: Binding(get: { vm.demoCharging }, set: { vm.setDemoCharging($0) }))
            Text("Simulated scooter: pick any NAVEE model to see the controls Cruisr offers it, and drive the battery, speed and charging to see the app react.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(16)
        .background(card(20))
    }

    // MARK: Range

    private var rangeCard: some View {
        Button { router.tab = .map } label: {
            VStack(alignment: .leading, spacing: 0) {
                MiniReachMap(reach: nav.reach, origin: nav.planOrigin)
                    .allowsHitTesting(false)
                .frame(height: 130)

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Where can you go?").font(.headline).foregroundStyle(Theme.text)
                        Text(rangeLine).font(.footnote).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Theme.accentText)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
            }
            .background(card(22))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Where can you go? \(rangeLine). Opens the map.")
    }

    private var rangeLine: String {
        guard let reach = nav.reach else {
            return nav.reachLoading ? String(localized: "Working out your range…") : String(localized: "Your range on the map")
        }
        let s = reach.span(roundTrip: false)
        guard s.max > 0 else { return String(localized: "At your reserve") }
        let from = nav.customStart.map { " from \($0.name)" } ?? " from here"
        if s.max - s.min < s.max * 0.12 { return "About " + NavDistance.short(s.max, metric: metric) + from }
        return NavDistance.short(s.min, metric: metric) + " to " + NavDistance.short(s.max, metric: metric) + from
    }

    // MARK: Last ride, attention

    private var lastRideCard: some View {
        Button { router.tab = .rides } label: {
            VStack(alignment: .leading, spacing: 8) {
                if let ride = rideStore.summaries.first {
                    RouteOutline(points: ride.outline, colors: ride.outlineColors)
                        .frame(height: 44)
                    Text(ride.title).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                    Text("\(Units.distance(ride.distanceKm, metric: metric) ?? "") · \(Int((ride.movingS / 60).rounded())) min")
                        .font(.subheadline.weight(.bold)).foregroundStyle(Theme.text).lineLimit(1)
                } else {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.title2).foregroundStyle(Theme.blue).frame(height: 44)
                    Text("Rides").font(.caption).foregroundStyle(Theme.muted)
                    Text("Record by themselves").font(.subheadline.weight(.bold)).foregroundStyle(Theme.text)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
            .background(card(20))
        }
        .buttonStyle(.plain)
    }

    private var dueCount: Int {
        guard !vm.isDemo, let s = r.serial else { return 0 }
        return maintenance.dueCount(for: Session.normalizedSerial(s), odometerKm: r.odometerKm)
    }

    private func smallCard(symbol: String, tint: Color, caption: String, title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.opacity(0.16)))
                .frame(height: 44, alignment: .leading)
            Text(caption).font(.caption).foregroundStyle(Theme.muted)
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.text).lineLimit(2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 124, alignment: .topLeading)
        .background(card(20))
    }
}

// MARK: - Slide to lock

/// Slide the knob all the way across to lock or unlock, like the old iPhone lock screen: a deliberate gesture,
/// so a pocket tap can't do it. Red means locked, green unlocked. When the scooter confirms, the whole track
/// fills with the new state's colour, the knob shows a tick, and a light two-beat haptic lands.
/// VoiceOver gets a plain button action.
struct SlideToLock: View {
    var locked: Bool?
    var action: () -> Void
    @State private var drag: CGFloat = 0
    @State private var travel: CGFloat = 1
    @State private var pending = false
    @State private var shimmer = false
    /// The state just confirmed by the scooter, shown for a moment before the slider resets.
    @State private var confirmed: Bool?

    private var isLocked: Bool { locked ?? false }
    private var label: String {
        if let c = confirmed { return c ? String(localized: "Locked") : String(localized: "Unlocked · ready to ride") }
        if pending { return isLocked ? String(localized: "Unlocking…") : String(localized: "Locking…") }
        return isLocked ? String(localized: "slide to unlock") : String(localized: "slide to lock")
    }
    /// The knob shows the state the scooter is in: red locked, green unlocked (grey when unknown).
    private var tint: Color { locked == nil ? Theme.muted : (isLocked ? Theme.danger : Theme.ok) }
    /// The colour of a just-confirmed state: green unlocked, red locked.
    private var confirmTint: Color { confirmed == false ? Theme.ok : Theme.danger }
    private let knob: CGFloat = 56
    private let inset: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let full = max(1, geo.size.width - knob - inset * 2)
            let progress = min(1, drag / full)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface)
                    .overlay(Capsule().strokeBorder((confirmed != nil ? confirmTint : tint).opacity(0.55), lineWidth: 1.5))
                Capsule().fill((confirmed != nil ? confirmTint : tint).opacity(confirmed != nil ? 0.9 : 0.18 + 0.25 * progress))
                    .frame(width: knob + inset * 2 + drag)
                if confirmed != nil {
                    Text(label)
                        .font(.headline)
                        .foregroundStyle(.black.opacity(0.85))
                        .frame(maxWidth: .infinity)
                        .padding(.trailing, knob)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                } else {
                    shimmerText
                        .frame(maxWidth: .infinity)
                        .padding(.leading, knob)
                        .opacity(pending ? 1 : max(0, 1 - progress * 1.6))
                }
                Circle().fill(confirmed != nil ? Color.white : tint)
                    .frame(width: knob, height: knob)
                    .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                    .overlay {
                        if confirmed != nil {
                            Image(systemName: "checkmark")
                                .font(.system(size: 22, weight: .heavy))
                                .foregroundStyle(confirmTint)
                                .transition(.scale.combined(with: .opacity))
                        } else if pending {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.black.opacity(0.8))
                        }
                    }
                    .scaleEffect(confirmed != nil ? 1.08 : 1)
                    .offset(x: inset + drag)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { v in
                                guard !pending, confirmed == nil, locked != nil else { return }
                                let was = drag
                                drag = min(max(0, v.translation.width), full)
                                // A tick as the knob reaches the end, so you know letting go will do it.
                                if was < full * 0.85, drag >= full * 0.85 { UISelectionFeedbackGenerator().selectionChanged() }
                            }
                            .onEnded { _ in
                                guard !pending, confirmed == nil else { return }
                                if drag >= full * 0.85 {
                                    withAnimation(.spring(response: 0.25)) { drag = full }
                                    complete()
                                } else {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { drag = 0 }
                                }
                            }
                    )
            }
            .onAppear { travel = full }
            .onChange(of: geo.size.width) { travel = full }
        }
        .frame(height: knob + inset * 2)
        .onChange(of: locked) { _, new in
            let ours = pending
            pending = false
            guard ours, let new else {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { drag = 0 }
                return
            }
            celebrate(new)
        }
        .task(id: pending) {
            // No answer from the scooter: put the knob back so it can be tried again.
            guard pending else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if pending {
                pending = false
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                withAnimation(.spring) { drag = 0 }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locked == nil ? "Lock status unknown" : (isLocked ? "Scooter locked" : "Scooter unlocked"))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isLocked ? "Double-tap to unlock" : "Double-tap to lock")
        .accessibilityAction { if locked != nil, !pending { complete() } }
    }

    private var shimmerText: some View {
        Text(label)
            .font(.headline)
            .foregroundStyle(Theme.muted)
            .overlay {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, Theme.text, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.45)
                        .offset(x: shimmer ? g.size.width : -g.size.width * 0.45)
                }
                .mask(Text(label).font(.headline))
            }
            .onAppear {
                withAnimation(.linear(duration: 2.4).repeatForever(autoreverses: false)) { shimmer = true }
            }
    }

    private func complete() {
        pending = true
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        action()
    }

    /// The scooter confirmed: fill the track, clunk-click, hold a moment, then reset for the next slide.
    private func celebrate(_ nowLocked: Bool) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
            confirmed = nowLocked
            drag = travel
        }
        // A firm but not heavy tap, then a soft echo.
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.55)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11) {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.4)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) {
                confirmed = nil
                drag = 0
            }
        }
    }
}

/// The Scooter tab's small range map: the same shape as the Map tab (outline plus the streets beside the
/// routes, drawn as one area), framed to fit, not interactive.
struct MiniReachMap: UIViewRepresentable {
    var reach: ReachMap?
    var origin: CLLocationCoordinate2D?

    final class Coordinator: NSObject, MKMapViewDelegate {
        var key = ""
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let poly = overlay as? ExploreMapView.ReachPolygon else { return MKOverlayRenderer(overlay: overlay) }
            let r = ExploreMapView.ReachRenderer(polygon: poly)
            r.areaColor = UIColor(Theme.accent).withAlphaComponent(poly.provisional ? 0.07 : 0.18)
            r.fillColor = nil
            r.strokeColor = UIColor(Theme.accent).withAlphaComponent(poly.provisional ? 0.45 : 1)
            r.lineWidth = 2
            if poly.provisional { r.lineDashPattern = [2, 6] }
            return r
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            guard !(annotation is MKUserLocation) else { return nil }
            let v = MKAnnotationView(annotation: annotation, reuseIdentifier: "dot")
            let size: CGFloat = 14
            let dot = UIView(frame: CGRect(x: 0, y: 0, width: size, height: size))
            dot.backgroundColor = UIColor(Theme.accent)
            dot.layer.cornerRadius = size / 2
            dot.layer.borderWidth = 3
            dot.layer.borderColor = UIColor(Theme.bg).cgColor
            v.addSubview(dot)
            v.frame = dot.frame
            return v
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.isUserInteractionEnabled = false
        map.showsCompass = false
        map.overrideUserInterfaceStyle = .dark
        let cfg = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        cfg.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = cfg
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let key = "\(reach?.hashKey ?? "-")|\(origin.map { "\($0.latitude),\($0.longitude)" } ?? "-")"
        guard key != context.coordinator.key else { return }
        context.coordinator.key = key
        map.removeOverlays(map.overlays)
        map.removeAnnotations(map.annotations)
        var frame = MKMapRect.null
        if let reach {
            let pts = reach.polygon(roundTrip: false).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
            if pts.count >= 3 {
                let poly = ExploreMapView.ReachPolygon(coordinates: pts, count: pts.count)
                poly.provisional = reach.isProvisional
                poly.setDiscs(reach.corridor(roundTrip: false))
                map.addOverlay(poly, level: .aboveRoads)
                frame = poly.boundingMapRect
            }
        }
        if let origin {
            let a = MKPointAnnotation(); a.coordinate = origin
            map.addAnnotation(a)
            if frame.isNull { map.setRegion(MKCoordinateRegion(center: origin, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: false) }
        }
        if !frame.isNull {
            map.setVisibleMapRect(frame, edgePadding: UIEdgeInsets(top: 12, left: 12, bottom: 12, right: 12), animated: false)
        }
    }
}
