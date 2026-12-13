import SwiftUI
import MapKit
import NaveeCore

/// Which tab is showing; cards on one tab can send you to another (the range card opens Map).
@MainActor
final class TabRouter: ObservableObject {
    enum Tab: Hashable { case scooter, map, rides, you }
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

            NavigationStack { YouView() }
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(TabRouter.Tab.you)
        }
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
    @State private var mapCamera: MapCameraPosition = .automatic

    private var r: Readings { vm.readings }
    private var metric: Bool { vm.useMetric }
    private var charging: Bool { (r.chargingStateRaw ?? 0) != 0 || (r.current ?? 0) < -0.05 }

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
                rangeCard
                HStack(alignment: .top, spacing: 12) {
                    lastRideCard
                    attentionCard
                }
                HomeInsightCard()
                    .buttonStyle(.plain)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(card(20))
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
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .background(Theme.bg)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(isPresented: $showReadings) { DetailView() }
        .onAppear { nav.requestLocation(); nav.loadReach() }
        .onDisappear { nav.stopLocationIfIdle() }
        .onChange(of: nav.reach?.hashKey) { mapCamera = .automatic }
        .onChange(of: r.batteryPercent) { nav.recomputeReach() }
        .alert("Rename scooter", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { if let s = vm.currentSaved { vm.rename(s, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.currentSaved?.shared == true ? "Only on this iPhone. Leave it empty to use the owner's name again."
                                                 : "Phones you've shared it with see the new name too.")
        }
        .sheet(item: $sharing) { s in ShareScooterView(scooter: s) }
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
                    Menu {
                        ForEach(vm.savedScooters.filter { $0.serial != vm.currentSaved?.serial }) { s in
                            Button { vm.switchTo(s) } label: { Label("Switch to \(s.name)", systemImage: "arrow.left.arrow.right") }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(vm.displayName).font(.title2.weight(.bold)).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                        }
                        .foregroundStyle(Theme.text)
                    }
                    .accessibilityLabel("\(vm.displayName). Switch scooter")
                } else {
                    Text(vm.displayName).font(.title2.weight(.bold)).lineLimit(1)
                }
                HStack(spacing: 6) {
                    Circle().fill(Theme.ok).frame(width: 7, height: 7)
                    Text(statusLine).lineLimit(1)
                }
                .font(.footnote).foregroundStyle(Theme.ok)
            }
            Spacer(minLength: 0)
            Menu {
                if let s = vm.currentSaved {
                    Button { newName = s.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    if vm.canShare(s) {
                        Button { sharing = s } label: { Label("Share with family", systemImage: "person.2") }
                    }
                }
                Button { showReadings = true } label: { Label("All readings", systemImage: "list.bullet") }
                Divider()
                Button(role: vm.isDemo ? nil : .destructive) { vm.disconnectByPerson() } label: {
                    Label(vm.isDemo ? "Exit demo" : "Disconnect", systemImage: "xmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.bold))
                    .foregroundStyle(Theme.text)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Theme.surface).overlay(Circle().strokeBorder(Theme.outline.opacity(0.7))))
            }
            .accessibilityLabel("Scooter options")
        }
    }

    private var statusLine: String {
        var parts = [vm.isDemo ? String(localized: "Demo") : String(localized: "Connected")]
        if let mode = r.drivingModeRaw {
            parts.append(DriveMode.label(productID: ModelCatalog.driveModeProduct(for: vm.advertisedID), code: mode))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Battery

    private var heroCard: some View {
        HStack(spacing: 18) {
            BatteryGauge(percent: r.batteryPercent, charging: charging, subtitle: nil, size: 140)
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
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(Int(Units.distanceValue(km, metric: metric).rounded()))")
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                            Text(Units.distanceUnit(metric)).font(.headline).foregroundStyle(Theme.muted)
                        }
                        Text("range, scooter's estimate").font(.footnote).foregroundStyle(Theme.muted)
                    }
                }
                chips
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(card(26))
    }

    private var chips: some View {
        let items: [String] = [
            r.temperature.map { metric ? "\(Int($0.rounded()))°C pack" : "\(Int(($0 * 9 / 5 + 32).rounded()))°F pack" },
            r.batteryHealthPercent.map { "Health \($0)%" },
            r.speedKmh.flatMap { $0 > 0.5 ? Units.speed($0, metric: metric, decimals: 0) : nil },
        ].compactMap { $0 }
        return FlowChips(items: items)
    }

    // MARK: Demo

    private var demoCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
            Toggle("Charging", isOn: Binding(get: { vm.demoCharging }, set: { vm.setDemoCharging($0) }))
            Text("Simulated scooter: drive the battery, speed and charging to see the app react.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
        .padding(16)
        .background(card(20))
    }

    // MARK: Range

    private var rangeCard: some View {
        Button { router.tab = .map } label: {
            VStack(alignment: .leading, spacing: 0) {
                Map(position: $mapCamera, interactionModes: []) {
                    if let reach = nav.reach {
                        let pts = reach.polygon(roundTrip: false).map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lon) }
                        if pts.count >= 3 {
                            MapPolygon(coordinates: pts)
                                .foregroundStyle(Theme.accent.opacity(0.18))
                                .stroke(Theme.accent, lineWidth: 2)
                        }
                    }
                    if let o = nav.planOrigin {
                        Annotation("", coordinate: o) {
                            Circle().fill(Theme.accent).frame(width: 14, height: 14)
                                .overlay(Circle().strokeBorder(Theme.bg, lineWidth: 3))
                        }
                    }
                }
                .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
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
                    RouteOutline(points: ride.outline)
                        .stroke(Theme.blue, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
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

    @ViewBuilder private var attentionCard: some View {
        if dueCount > 0 {
            NavigationLink { MaintenanceView() } label: {
                smallCard(symbol: "wrench.and.screwdriver.fill", tint: Theme.orange, caption: "Maintenance",
                          title: dueCount == 1 ? "1 check due" : "\(dueCount) checks due")
            }
            .buttonStyle(.plain)
        } else {
            NavigationLink { BatteryView() } label: {
                smallCard(symbol: charging ? "battery.100percent.bolt" : "battery.75percent", tint: Theme.ok,
                          caption: "Battery", title: charges.current != nil ? "Logging charge" : "Health and charging")
            }
            .buttonStyle(.plain)
        }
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

/// A ride's route outline scaled into its frame (north up, aspect kept).
struct RouteOutline: Shape {
    var points: [GeoPoint]

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard points.count >= 2 else { return p }
        let lats = points.map(\.lat), lons = points.map(\.lon)
        let minLat = lats.min()!, maxLat = lats.max()!, minLon = lons.min()!, maxLon = lons.max()!
        let k = cos(((minLat + maxLat) / 2) * .pi / 180)
        let w = max((maxLon - minLon) * k, 1e-9), h = max(maxLat - minLat, 1e-9)
        let scale = min(rect.width / w, rect.height / h)
        let ox = rect.minX + (rect.width - w * scale) / 2, oy = rect.minY + (rect.height - h * scale) / 2
        for (i, g) in points.enumerated() {
            let pt = CGPoint(x: ox + (g.lon - minLon) * k * scale, y: oy + (maxLat - g.lat) * scale)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

/// Small grey capsules that wrap onto more lines.
struct FlowChips: View {
    var items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(items, id: \.self) { chip($0) } }
            VStack(alignment: .leading, spacing: 6) { ForEach(items, id: \.self) { chip($0) } }
        }
    }
    private func chip(_ s: String) -> some View {
        Text(s).font(.caption).foregroundStyle(Theme.text.opacity(0.85))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
    }
}

// MARK: - Slide to lock

/// Slide the knob all the way across to lock or unlock, like the old iPhone lock screen: a deliberate gesture,
/// so a pocket tap can't do it. VoiceOver gets a plain button action.
struct SlideToLock: View {
    var locked: Bool?
    var action: () -> Void
    @State private var drag: CGFloat = 0
    @State private var pending = false
    @State private var shimmer = false

    private var isLocked: Bool { locked ?? false }
    private var label: String {
        if pending { return isLocked ? String(localized: "Unlocking…") : String(localized: "Locking…") }
        return isLocked ? String(localized: "slide to unlock") : String(localized: "slide to lock")
    }
    private var tint: Color { isLocked ? Theme.accent : Theme.orange }
    private let knob: CGFloat = 56
    private let inset: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - knob - inset * 2)
            let progress = min(1, drag / travel)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.surface)
                    .overlay(Capsule().strokeBorder(tint.opacity(0.55), lineWidth: 1.5))
                Capsule().fill(tint.opacity(0.18))
                    .frame(width: knob + inset * 2 + drag)
                shimmerText
                    .frame(maxWidth: .infinity)
                    .padding(.leading, knob)
                    .opacity(pending ? 1 : max(0, 1 - progress * 1.6))
                Circle().fill(tint)
                    .frame(width: knob, height: knob)
                    .overlay {
                        if pending {
                            ProgressView().tint(.black)
                        } else {
                            Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                                .font(.system(size: 22, weight: .bold))
                                .foregroundStyle(.black.opacity(0.8))
                        }
                    }
                    .offset(x: inset + drag)
                    .gesture(
                        DragGesture(minimumDistance: 2)
                            .onChanged { v in
                                guard !pending, locked != nil else { return }
                                drag = min(max(0, v.translation.width), travel)
                            }
                            .onEnded { _ in
                                guard !pending else { return }
                                if drag >= travel * 0.85 {
                                    withAnimation(.spring(response: 0.25)) { drag = travel }
                                    complete()
                                } else {
                                    withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { drag = 0 }
                                }
                            }
                    )
            }
        }
        .frame(height: knob + inset * 2)
        .onChange(of: locked) {
            pending = false
            withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { drag = 0 }
        }
        .task(id: pending) {
            // No answer from the scooter: put the knob back so it can be tried again.
            guard pending else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if pending { pending = false; withAnimation(.spring) { drag = 0 } }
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
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        action()
    }
}
