import SwiftUI
import MapKit
import AVFoundation
import NaveeCore

/// Map-first Navigate: move the map around, see how far the charge reaches (one way or round trip), filter
/// for places worth riding to, tap any place (or long-press anywhere), check the range, then route and ride.
/// A battery slider plans with a different charge ("if I leave at 62%", "if I charge to 90%").
struct NavigateView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore
    @StateObject private var search = PlaceSearch()
    @StateObject private var pois = POISearch()
    @State private var recents = RecentSearches.load()
    @State private var picked: PickedPlace?
    @State private var region: MKCoordinateRegion?
    @State private var recenterTick = 0
    @State private var showSettings = false
    @AppStorage("nav.reach.roundTrip") private var roundTrip = false
    @AppStorage("nav.explore.satellite") private var satellite = false
    /// The bottom panel shrunk to the search bar and a summary line, for more map. Remembered.
    @AppStorage("nav.panel.collapsed") private var panelCollapsed = false
    @FocusState private var searchFocused: Bool
    /// The route preview shrunk to one line so the route can be seen on the map. Opens again for each new route.
    @State private var previewCollapsed = false
    /// Picking a stop to add to the previewed route: the panel goes back to search and the place card adds
    /// the place as a stop instead of routing to it.
    @State private var addingStop = false
    /// Stop list: the row being dragged by its handle and how far, and the row swiped open to remove.
    @State private var dragIndex: Int?
    @State private var dragOffset: CGFloat = 0
    @State private var swipedRow: ObjectIdentifier?
    @State private var swipeOffset: CGFloat = 0
    @State private var swipeBase: CGFloat = 0
    /// The route preview's battery slider: one line until tapped.
    @State private var previewBatteryOpen = false

    private var metric: Bool { nav.metric }
    private var inPreview: Bool { nav.phase == .preview && nav.route != nil }

    var body: some View {
        ZStack(alignment: .bottom) {
            ExploreMapView(
                reach: inPreview || nav.phase == .planning ? nil : nav.reach,
                roundTrip: roundTrip,
                places: mapPlaces,
                activeFilter: pois.active,
                picked: picked,
                route: inPreview ? nav.route : nil,
                emptyAtM: nav.forecast.flatMap { $0.rangeToEmptyM < $0.remainingM ? $0.rangeToEmptyM : nil },
                satellite: satellite,
                recenterTick: recenterTick,
                origin: nav.planOrigin,
                showOriginMarker: nav.customStart != nil || (vm.isDemo && nav.userCoordinate == nil),
                originTitle: nav.customStart?.name ?? "Start",
                bottomInset: inPreview && !addingStop ? (previewCollapsed ? 230 : 480) : 300,
                onPick: { p in
                    guard !inPreview || addingStop, nav.phase != .planning else { return }
                    searchFocused = false
                    withAnimation(.snappy) { picked = p }
                },
                onLongPress: dropPin,
                onRegionChange: { region = $0 })
            // The map runs edge to edge, up under the status bar and the (glass) navigation bar.
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topControls
                Spacer(minLength: 0)
            }
            .animation(.snappy, value: checkingRoads)

            panel
        }
        .background(Theme.bg)
        .navigationTitle("Map")
        // No header: the map runs to the top of the screen; range settings sits with the map buttons.
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $showSettings) {
            NavigationStack { RangeSettingsView() }
                .environmentObject(nav)
                .environmentObject(vm)
                .presentationDetents([.medium, .large])
        }
        .onAppear {
            nav.requestLocation()
            nav.loadReach()
            if let c = nav.planOrigin { search.setRegion(around: c) }
        }
        .onDisappear { nav.stopLocationIfIdle() }
        .onChange(of: nav.userCoordinate?.latitude) {
            nav.loadReach()
            if let c = nav.planOrigin { search.setRegion(around: c) }
        }
        .onChange(of: vm.readings.batteryPercent) { nav.recomputeReach() }
        .onChange(of: vm.currentSaved?.serial) { nav.refreshPreview(); nav.loadReach() }
        .onChange(of: nav.route?.id) { previewCollapsed = false }
        .onChange(of: inPreview) { if !inPreview { addingStop = false } }
        .onChange(of: nav.customStart) { if let c = nav.planOrigin { search.setRegion(around: c) } }
    }

    // MARK: Map content

    private var mapPlaces: [MapPlace] {
        pois.items.map { item in
            let c = item.placemark.coordinate
            return MapPlace(item: item, filter: pois.active,
                            status: nav.reach?.estimate(to: GeoPoint(lat: c.latitude, lon: c.longitude)).status)
        }
    }

    private func estimate(_ c: CLLocationCoordinate2D) -> ReachEstimate? {
        nav.reach?.estimate(to: GeoPoint(lat: c.latitude, lon: c.longitude))
    }

    private func dropPin(_ c: CLLocationCoordinate2D) {
        guard !inPreview || addingStop, nav.phase != .planning else { return }
        searchFocused = false
        let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
        item.name = "Dropped pin"
        withAnimation(.snappy) { picked = PickedPlace(item: item, fromMap: false) }
        // Put a name on it if there is one (street address, park, …).
        CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)) { marks, _ in
            guard let m = marks?.first else { return }
            DispatchQueue.main.async {
                guard let cur = picked, cur.coordinate.latitude == c.latitude, cur.coordinate.longitude == c.longitude else { return }
                let named = MKMapItem(placemark: MKPlacemark(coordinate: c))
                named.name = m.name ?? "Dropped pin"
                let street = [m.subThoroughfare, m.thoroughfare].compactMap { $0 }.joined(separator: " ")
                let sub = [named.name == street || street.isEmpty ? nil : street, m.locality].compactMap { $0 }.joined(separator: ", ")
                picked = PickedPlace(item: named, fromMap: false, subtitle: sub)
            }
        }
    }

    // MARK: Top controls

    private var topControls: some View {
        HStack(alignment: .top) {
            Spacer()
            if checkingRoads, !inPreview {
                checkingChip
                    .padding(.leading, 52)
                    .transition(.move(edge: .top).combined(with: .opacity))
            } else if pois.isStale(for: region), !inPreview {
                Button { pois.search(in: region) } label: {
                    Label("Search this area", systemImage: "arrow.clockwise")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.outline.opacity(0.6)))
                }
                .foregroundStyle(Theme.text)
                .padding(.leading, 52)
            }
            Spacer()
            VStack(spacing: 10) {
                mapButton("slider.horizontal.3", label: "Range settings") { showSettings = true }
                mapButton(satellite ? "map.fill" : "globe.americas.fill", label: satellite ? "Map" : "Satellite") {
                    satellite.toggle()
                }
                if !inPreview {
                    mapButton("location.fill", label: "Show my range") { recenterTick += 1 }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    /// Still swapping the first straight-line guess for real routes: the shape will change.
    private var checkingRoads: Bool {
        guard nav.phase != .planning else { return false }
        return nav.reachLoading || (nav.roadRaysRunning && (nav.reach?.isProvisional ?? true))
    }

    /// Floats at the top of the map while the range is being checked, so nobody takes the first rough shape
    /// (straight lines, even over water) for the answer.
    private var checkingChip: some View {
        VStack(spacing: 2) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).tint(Theme.accentText)
                Text(nav.reachLoading ? "Estimating your range…"
                                      : "Checking real roads · \(nav.roadRaysDone) of \(nav.roadRayTotal)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
            }
            Text("Rough shape until it's done")
                .font(.caption2)
                .foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.5)))
        .foregroundStyle(Theme.text)
        .accessibilityElement(children: .combine)
    }

    private func mapButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 42, height: 42)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Theme.outline.opacity(0.6)))
        }
        .accessibilityLabel(label)
    }

    // MARK: Bottom panel

    private var panel: some View {
        VStack(alignment: .leading, spacing: 12) {
            if nav.phase == .planning {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Finding a route and checking the hills…").foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if inPreview, addingStop {
                if let p = picked { placeCard(p) } else { stopPicker }
            } else if inPreview, let route = nav.route {
                previewGrabber
                if previewCollapsed {
                    collapsedPreview(route)
                } else {
                    ScrollView { preview(route) }
                        .frame(maxHeight: 400)
                        .scrollBounceBehavior(.basedOnSize)
                }
            } else if let p = picked {
                placeCard(p)
            } else {
                explorePanel
            }
            if let e = nav.error {
                Label(e, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Theme.orange)
            }
        }
        .padding(14)
        // See-through so the map (and the route) shows behind the panel.
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface.opacity(0.55)))
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.outline.opacity(0.5)))
        .shadow(color: .black.opacity(0.35), radius: 12, y: 4)
        .padding(.horizontal, 8)
        .padding(.bottom, 6)
    }

    // MARK: Adding a stop

    /// Search, filter chips or the map to pick a stop on the way.
    @ViewBuilder private var stopPicker: some View {
        HStack {
            Label("Add a stop", systemImage: "mappin.and.ellipse").font(.headline)
            Spacer()
            Button("Cancel") { withAnimation(.snappy) { addingStop = false; picked = nil } }
                .foregroundStyle(Theme.accentText)
        }
        searchField
        if !search.query.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(search.results, id: \.self) { r in
                        resultRow(title: r.title, subtitle: r.subtitle, symbol: "mappin.circle.fill") {
                            Task {
                                guard let item = await search.mapItem(for: r) else { return }
                                search.query = ""
                                searchFocused = false
                                withAnimation(.snappy) { picked = PickedPlace(item: item, fromMap: false, subtitle: r.subtitle) }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 260)
            .scrollDismissesKeyboard(.interactively)
        } else {
            filterChips
            Text("Search, tap a place on the map, or touch and hold to drop a pin. Stops go where they add the least detour; you can reorder them after.")
                .font(.caption).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Explore (search, filters, battery)

    @ViewBuilder private var explorePanel: some View {
        grabber
        searchField
        if searchFocused || !search.query.isEmpty {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if search.query.isEmpty {
                        recentsList
                    } else {
                        ForEach(search.results, id: \.self) { r in
                            resultRow(title: r.title, subtitle: r.subtitle, symbol: "mappin.circle.fill") {
                                Task {
                                    guard let item = await search.mapItem(for: r) else { return }
                                    search.query = ""
                                    searchFocused = false
                                    withAnimation(.snappy) { picked = PickedPlace(item: item, fromMap: false, subtitle: r.subtitle) }
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 300)
            .scrollDismissesKeyboard(.interactively)
        } else if panelCollapsed {
            collapsedSummary
        } else {
            filterChips
            batteryCard
        }
    }

    /// Drag down (or tap) to shrink the panel to the search bar and a one-line summary; drag up to bring it back.
    private var grabber: some View {
        Capsule()
            .fill(Theme.outline)
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, -6)
            .padding(.bottom, 2)
            .contentShape(Rectangle().inset(by: -12))
            .onTapGesture { togglePanel() }
            .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                if v.translation.height > 30, !panelCollapsed { togglePanel() }
                if v.translation.height < -30, panelCollapsed { togglePanel() }
            })
            .accessibilityElement()
            .accessibilityLabel(panelCollapsed ? "Show range and filters" : "Hide range and filters")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { togglePanel() }
    }

    private func togglePanel() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { panelCollapsed.toggle() }
    }

    /// The collapsed panel: battery, range and the active filter in one tappable line.
    private var collapsedSummary: some View {
        Button { togglePanel() } label: {
            HStack(spacing: 8) {
                Image(systemName: batterySymbol(planPercent ?? 50))
                    .foregroundStyle(nav.whatIfPercent == nil ? Theme.ok : Theme.accentText)
                Text(planPercent.map { "\(Int($0.rounded()))%" } ?? "—").fontWeight(.semibold).monospacedDigit()
                if let r = nav.reach {
                    let s = r.span(roundTrip: roundTrip)
                    Text("·").foregroundStyle(Theme.dim)
                    Text((checkingRoads ? "checking roads… " : roundTrip ? "round trip " : "reach ") + spanText(s)).lineLimit(1)
                } else if nav.reachLoading || nav.roadRaysRunning {
                    ProgressView().controlSize(.mini)
                }
                if let f = pois.active {
                    Text("·").foregroundStyle(Theme.dim)
                    Label(f.label, systemImage: f.symbol).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
            }
            .font(.subheadline)
            .foregroundStyle(Theme.text)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the range and filters")
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Where to?", text: $search.query)
                    .focused($searchFocused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !search.query.isEmpty {
                    Button { search.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted) }
                        .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            if searchFocused || !search.query.isEmpty {
                Button("Cancel") { search.query = ""; searchFocused = false }
                    .foregroundStyle(Theme.accentText)
            }
        }
    }

    @ViewBuilder private var recentsList: some View {
        if recents.isEmpty {
            Text("Search for a place, tap one on the map, or touch and hold anywhere to drop a pin.")
                .font(.footnote).foregroundStyle(Theme.muted).padding(.vertical, 8)
        } else {
            HStack {
                Text("Recent").font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer()
                Button("Clear") { recents = []; RecentSearches.save([]) }.font(.caption)
            }
            .padding(.vertical, 4)
            ForEach(recents) { p in
                resultRow(title: p.name, subtitle: p.subtitle, symbol: "clock.arrow.circlepath") {
                    searchFocused = false
                    withAnimation(.snappy) { picked = PickedPlace(item: p.mapItem, fromMap: false, subtitle: p.subtitle) }
                }
            }
        }
    }

    private func resultRow(title: String, subtitle: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol).foregroundStyle(Theme.muted).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(Theme.text).lineLimit(1)
                    if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var filterChips: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    placesMenu
                    // A pick from the menu that isn't one of the quick chips shows up front, so it can be turned off.
                    if let f = pois.active, !POIFilter.quick.contains(f) { chip(f) }
                    ForEach(POIFilter.quick) { f in chip(f) }
                }
            }
            if let f = pois.active {
                HStack(spacing: 12) {
                    if pois.loading {
                        ProgressView().controlSize(.small)
                        Text("Finding \(f.label.lowercased())…").foregroundStyle(Theme.muted)
                    } else if pois.items.isEmpty {
                        Text("No \(f.label.lowercased()) found here. Move or zoom out the map, then search this area.")
                            .foregroundStyle(Theme.muted)
                    } else if nav.reach != nil {
                        legendDot(Theme.accent, "There and back")
                        legendDot(Theme.orange, "One way")
                        legendDot(Theme.dim, "Out of range")
                    }
                }
                .font(.caption)
            }
        }
    }

    private func chip(_ f: POIFilter) -> some View {
        let on = pois.active == f
        return Button { pois.toggle(f, region: region) } label: {
            Label(f.label, systemImage: f.symbol)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(Capsule().fill(on ? Theme.accent : Theme.raised))
                .foregroundStyle(on ? Color.black : Theme.text)
        }
        .buttonStyle(.plain)
    }

    /// Every kind of place, grouped, in a dropdown.
    private var placesMenu: some View {
        var sections: [[StaticMenu.Item]] = []
        var titles: [String] = []
        if pois.active != nil {
            sections.append([.init(title: String(localized: "Clear filter"), symbol: "xmark", destructive: true) { pois.clear() }])
            titles.append("")
        }
        for g in POIFilter.groups {
            titles.append(g.title)
            sections.append(g.filters.map { f in
                StaticMenu.Item(title: f.label, symbol: pois.active == f ? "checkmark" : f.symbol) {
                    if pois.active != f { pois.toggle(f, region: region) }
                }
            })
        }
        // A UIKit menu: SwiftUI's rebuilt itself whenever the map screen redrew, which made the open menu flash.
        return Label("Places", systemImage: "line.3.horizontal.decrease.circle")
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Capsule().strokeBorder(Theme.accent.opacity(0.8)))
            .foregroundStyle(Theme.accentText)
            .overlay(StaticMenu(sections: sections, sectionTitles: titles, key: pois.active?.id ?? "",
                                accessibilityLabel: String(localized: "All place types")))
    }

    private func legendDot(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 4) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).foregroundStyle(Theme.muted)
        }
    }

    // MARK: Battery and reach

    /// The % the map is planning with.
    private var planPercent: Double? { nav.whatIfPercent ?? nav.scooterPercent }

    private var batteryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            startRow
            scooterRow
            batteryPlanner()
            Picker("Range", selection: $roundTrip) {
                Text("One way").tag(false)
                Text("Round trip").tag(true)
            }
            .pickerStyle(.segmented)
            reachSummary
        }
    }

    /// The % to plan with and a slider for "what if" levels, with a marker at the scooter's real level. On the
    /// Map's range card (always open) and the route preview (one line until tapped).
    private func batteryPlanner(collapsible: Bool = false) -> some View {
        let open = !collapsible || previewBatteryOpen
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: batterySymbol(planPercent ?? 50))
                    .foregroundStyle(nav.whatIfPercent == nil ? Theme.ok : Theme.accentText)
                Text(planPercent.map { "\(Int($0.rounded()))%" } ?? "—")
                    .font((open ? Font.title3 : Font.subheadline).weight(.semibold)).monospacedDigit()
                Text(batterySource).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 0)
                if nav.whatIfPercent != nil, let real = nav.scooterPercent {
                    Button("Back to \(Int(real.rounded()))%") { nav.whatIfPercent = nil }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accentText)
                        .buttonStyle(.borderless)
                }
                if collapsible {
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                guard collapsible else { return }
                withAnimation(.snappy) { previewBatteryOpen.toggle() }
            }
            .accessibilityAddTraits(collapsible ? .isButton : [])
            .accessibilityHint(collapsible ? (open ? "Hides the battery slider" : "Plan with a different battery level") : "")
            if open {
                VStack(spacing: 0) {
                    Slider(value: Binding(get: { planPercent ?? 50 }, set: setPlanPercent),
                           in: 5...100, step: 1)
                        .tint(Theme.accent)
                        .accessibilityLabel("Battery level to plan with")
                    if let real = nav.scooterPercent { nowMarker(real) }
                }
            }
        }
    }

    /// The battery slider moved. Within 2% of the scooter's real level it snaps there (back to the real
    /// battery) with a tap of haptic feedback, so the real level is easy to find again by feel.
    private func setPlanPercent(_ v: Double) {
        let value = v.rounded()
        guard let real = nav.scooterPercent else { nav.whatIfPercent = value; return }
        if abs(value - real.rounded()) <= 2 {
            if nav.whatIfPercent != nil { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            nav.whatIfPercent = nil
        } else {
            nav.whatIfPercent = value
        }
    }

    /// A small tick under the slider at the scooter's real level ("now 80%"), so a what-if level is easy to
    /// tell apart from the real one.
    private func nowMarker(_ real: Double) -> some View {
        GeometryReader { g in
            // The slider's track runs inside its thumb's radius at each end.
            let inset: CGFloat = 14
            let frac = CGFloat((min(100, max(5, real)) - 5) / 95)
            let x = inset + frac * max(0, g.size.width - inset * 2)
            VStack(spacing: 1) {
                Image(systemName: "arrowtriangle.up.fill").font(.system(size: 7))
                Text("now \(Int(real.rounded()))%").font(.caption2.weight(.semibold)).monospacedDigit()
            }
            .foregroundStyle(Theme.ok)
            .fixedSize()
            .position(x: min(max(x, 26), max(26, g.size.width - 26)), y: 11)
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }

    /// Where the plan starts: here, or a place chosen with "Start here" on a place card.
    private var startRow: some View {
        HStack(spacing: 8) {
            Image(systemName: nav.customStart == nil ? "location.fill" : "mappin.circle.fill")
                .foregroundStyle(Theme.accentText)
            if let s = nav.customStart {
                Text("From \(s.name)").fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
                Spacer(minLength: 0)
                Button("Use my location") { nav.customStart = nil }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accentText)
            } else {
                Text("From my location").fontWeight(.semibold).foregroundStyle(Theme.text)
                Spacer(minLength: 0)
                Text("Tap a place to start elsewhere").font(.caption).foregroundStyle(Theme.dim).lineLimit(1)
            }
        }
        .font(.subheadline)
    }

    /// Which scooter the plan is for, with a picker when there's more than one.
    @ViewBuilder private var scooterRow: some View {
        if vm.isDemo {
            Label("Demo scooter", systemImage: "scooter").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
        } else if let current = nav.planScooter {
            HStack(spacing: 8) {
                if vm.savedScooters.count > 1 {
                    Frozen(key: vm.savedScooters.map(scooterMenuTitle).joined(separator: "|") + "|" + current.serial) {
                    Menu {
                        ForEach(vm.savedScooters) { sc in
                            Button { nav.planSerial = sc.serial } label: {
                                if sc.serial == current.serial {
                                    Label(scooterMenuTitle(sc), systemImage: "checkmark")
                                } else {
                                    Text(scooterMenuTitle(sc))
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "scooter")
                            Text(current.name).fontWeight(.semibold).lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.caption2)
                        }
                        .foregroundStyle(Theme.text)
                    }
                    .accessibilityLabel("Scooter: \(current.name). Change scooter")
                    }
                    .equatable()
                } else {
                    Label(current.name, systemImage: "scooter").fontWeight(.semibold).foregroundStyle(Theme.text).lineLimit(1)
                }
                let model = ModelCatalog.name(for: current.modelID)
                if model != current.name {
                    Text(model).font(.caption).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if nav.planningConnected {
                    Text("Connected").font(.caption.weight(.semibold)).foregroundStyle(Theme.ok)
                }
            }
            .font(.subheadline)
        }
    }

    private func scooterMenuTitle(_ sc: SavedScooter) -> String {
        var t = sc.name
        if sc.serial == vm.myScooterSerial { t += " ★" }
        if sc.serial == vm.currentSaved?.serial { t += " · connected" }
        else if let k = nav.lastKnownPacks[sc.serial] { t += " · \(Int(k.percent.rounded()))%" }
        return t
    }

    private var batterySource: String {
        if nav.whatIfPercent != nil { return "what if" }
        if nav.planningConnected { return vm.isDemo ? "demo scooter" : "now" }
        if let k = nav.lastKnown {
            let f = RelativeDateTimeFormatter(); f.unitsStyle = .short
            return "last reading, " + f.localizedString(for: k.date, relativeTo: Date())
        }
        return "no reading yet, slide to plan"
    }

    private func batterySymbol(_ pct: Double) -> String {
        switch pct { case ..<13: return "battery.0percent"; case ..<38: return "battery.25percent"
                     case ..<63: return "battery.50percent"; case ..<88: return "battery.75percent"
                     default: return "battery.100percent" }
    }

    @ViewBuilder private var reachSummary: some View {
        if let r = nav.reach {
            let s = r.span(roundTrip: roundTrip)
            VStack(alignment: .leading, spacing: 3) {
                if s.max <= 0 {
                    Text("At or below your \(Int(nav.settings.reservePercent))% reserve.").foregroundStyle(Theme.orange)
                } else if checkingRoads {
                    Text(roundTrip ? "Roughly \(spanText(s)) out and back so far" : "Roughly \(spanText(s)) so far")
                    Text("This is a first guess in straight lines. It firms up as real roads come back.")
                        .font(.caption).foregroundStyle(Theme.orange)
                } else if roundTrip {
                    Text("Go out \(spanText(s)) and still make it back")
                } else {
                    Text("Reach \(spanText(s)), depending on direction")
                }
                if nav.roadRaysRunning, nav.roadRaysDone < nav.roadRayTotal {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Checking real roads: \(nav.roadRaysDone) of \(nav.roadRayTotal) directions")
                        ProgressView(value: Double(nav.roadRaysDone), total: Double(nav.roadRayTotal)).tint(Theme.accent)
                    }
                    .font(.caption).foregroundStyle(Theme.muted)
                } else if nav.roadRaysRunning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text("Following roads further out for the extra range…")
                    }
                    .font(.caption).foregroundStyle(Theme.muted)
                } else if r.roadRays == r.bearingsDeg.count {
                    Label("Following real roads in every direction", systemImage: "checkmark.circle.fill")
                        .font(.caption).foregroundStyle(Theme.accentText)
                }
                if let issue = nav.roadIssue, !nav.roadRaysRunning {
                    Label(issue, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Theme.orange)
                }
                Text(reachFootnote(r)).font(.caption2).foregroundStyle(Theme.dim)
            }
            .font(.subheadline)
        } else if nav.reachLoading {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking hills and wind around you…").font(.subheadline).foregroundStyle(Theme.muted)
            }
        } else if nav.planOrigin == nil {
            Text("Waiting for your location to show your range.").font(.subheadline).foregroundStyle(Theme.muted)
        }
    }

    private func spanText(_ s: (min: Double, max: Double)) -> String {
        if s.max - s.min < s.max * 0.12 { return "about " + NavDistance.short(s.max, metric: metric) }
        return NavDistance.short(s.min, metric: metric) + " to " + NavDistance.short(s.max, metric: metric)
    }

    private func reachFootnote(_ r: ReachMap) -> String {
        var parts: [String] = []
        if r.roadRays == 0 {
            parts.append("Straight-line estimate allowing for road detours")
        } else if r.roadRays < r.bearingsDeg.count {
            parts.append("Apple Maps routes in \(r.roadRays) of \(r.bearingsDeg.count) directions, estimates elsewhere")
        } else {
            parts.append(nav.roadRaysAreBike ? "Apple Maps bike routes, including bike paths and trails"
                                             : "Apple Maps road routes avoiding highways (bike paths need iOS 26)")
        }
        parts.append(r.hasTerrain ? "hills" : "flat ground (terrain unavailable)")
        if let w = nav.weather, w.windSpeedMs > 0.5 { parts.append("today's wind") }
        return parts.joined(separator: ", ") + ", keeping your \(Int(nav.settings.reservePercent))% reserve. Tap a place for its exact route."
    }

    // MARK: Place card

    private func placeCard(_ p: PickedPlace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.name).font(.headline).foregroundStyle(Theme.text)
                    if !p.subtitle.isEmpty { Text(p.subtitle).font(.caption).foregroundStyle(Theme.muted) }
                }
                Spacer()
                Button { withAnimation(.snappy) { picked = nil } } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.muted)
                }
                .accessibilityLabel("Close")
            }
            if let e = estimate(p.coordinate) {
                Label(statusText(e.status), systemImage: statusSymbol(e.status))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(statusColor(e.status))
                Text(estimateLine(e)).font(.footnote).foregroundStyle(Theme.muted).monospacedDigit()
            } else if planPercent == nil {
                Text("Connect your scooter or set a battery level to check the range.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
            if let w = nav.whatIfPercent {
                Text("Planning with \(Int(w))% (what if)").font(.caption).foregroundStyle(Theme.accentText)
            }
            if addingStop {
                Button {
                    let c = p.coordinate
                    recordRecent(RecentPlace(name: p.name, subtitle: p.subtitle, lat: c.latitude, lon: c.longitude))
                    nav.addStop(p.item)
                    withAnimation(.snappy) { picked = nil; addingStop = false }
                } label: {
                    Label("Add stop", systemImage: "plus.circle.fill").frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(.black)
            } else {
                HStack(spacing: 10) {
                    Button {
                        let c = p.coordinate
                        recordRecent(RecentPlace(name: p.name, subtitle: p.subtitle, lat: c.latitude, lon: c.longitude))
                        nav.plan(to: p.item)
                    } label: {
                        Label("Route here", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                            .frame(maxWidth: .infinity).fontWeight(.semibold)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.accent)
                    .foregroundStyle(.black)

                    Button {
                        let c = p.coordinate
                        recordRecent(RecentPlace(name: p.name, subtitle: p.subtitle, lat: c.latitude, lon: c.longitude))
                        withAnimation(.snappy) {
                            nav.customStart = PlanStart(name: p.name, lat: c.latitude, lon: c.longitude)
                            picked = nil
                        }
                    } label: {
                        Label("Start here", systemImage: "mappin.and.ellipse").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accentText)
                }
            }
        }
    }

    private func statusText(_ s: ReachStatus) -> String {
        switch s {
        case .roundTrip: return "Enough charge to get there and back"
        case .oneWay: return "Enough to get there, but not back"
        case .outOfRange: return "Probably out of range"
        }
    }

    private func statusSymbol(_ s: ReachStatus) -> String {
        switch s {
        case .roundTrip: return "checkmark.circle.fill"
        case .oneWay: return "arrow.right.circle.fill"
        case .outOfRange: return "exclamationmark.triangle.fill"
        }
    }

    private func statusColor(_ s: ReachStatus) -> Color {
        switch s { case .roundTrip: return Theme.accentText; case .oneWay: return Theme.orange; case .outOfRange: return Theme.danger }
    }

    private func estimateLine(_ e: ReachEstimate) -> String {
        var parts = [NavDistance.short(e.distanceM, metric: metric) + " away"]
        if e.arrivalPercent > 0 { parts.append("arrive with ~\(Int(e.arrivalPercent.rounded()))%") }
        if e.roundTripPercent > 0 { parts.append("back with ~\(Int(e.roundTripPercent.rounded()))%") }
        return parts.joined(separator: " · ")
    }

    private func recordRecent(_ p: RecentPlace) {
        RecentSearches.add(p)
        recents = RecentSearches.load()
    }

    // MARK: Route preview

    /// Drag down (or tap) to shrink the preview to one line and see the whole route; drag up to bring it back.
    private var previewGrabber: some View {
        Capsule()
            .fill(Theme.outline)
            .frame(width: 40, height: 5)
            .frame(maxWidth: .infinity)
            .padding(.top, -6)
            .padding(.bottom, 2)
            .contentShape(Rectangle().inset(by: -12))
            .onTapGesture { togglePreview() }
            .gesture(DragGesture(minimumDistance: 10).onEnded { v in
                if v.translation.height > 30, !previewCollapsed { togglePreview() }
                if v.translation.height < -30, previewCollapsed { togglePreview() }
            })
            .accessibilityElement()
            .accessibilityLabel(previewCollapsed ? "Show route details" : "Hide route details")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { togglePreview() }
    }

    private func togglePreview() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { previewCollapsed.toggle() }
    }

    /// The collapsed preview: where, how far, whether the charge is enough, and Start when it's available.
    private func collapsedPreview(_ route: PlannedRoute) -> some View {
        HStack(spacing: 10) {
            Button { togglePreview() } label: {
                HStack(spacing: 8) {
                    if let f = nav.forecast {
                        Image(systemName: verdictSymbol(f)).foregroundStyle(verdictColor(f))
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(route.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(collapsedLine(route)).font(.caption).foregroundStyle(Theme.muted).monospacedDigit().lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                .foregroundStyle(Theme.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Shows the route details")
            if nav.canStartNavigation {
                Button {
                    picked = nil
                    nav.start()
                } label: {
                    Label(startLabel, systemImage: "location.north.line.fill").fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint((nav.forecast?.verdict.severity ?? 0) >= 2 ? Theme.danger : Theme.accent)
            }
        }
    }

    private func collapsedLine(_ route: PlannedRoute) -> String {
        var parts = [summary(route)]
        if let f = nav.forecast { parts.append("arrive \(max(0, Int(f.arrivalPercent.rounded())))%") }
        return parts.joined(separator: " · ")
    }

    private func verdictSymbol(_ f: RangeForecast) -> String {
        switch f.verdict {
        case .comfortable: return "checkmark.circle.fill"
        case .tight: return "exclamationmark.circle.fill"
        case .slowDown: return "tortoise.fill"
        case .cannotReach: return "bolt.slash.fill"
        }
    }

    private func verdictColor(_ f: RangeForecast) -> Color {
        switch f.verdict {
        case .comfortable: return Theme.ok
        case .tight: return Theme.orange
        case .slowDown, .cannotReach: return Theme.danger
        }
    }

    @ViewBuilder
    private func preview(_ route: PlannedRoute) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(route.name).font(.headline)
                    if nav.replanning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text("Updating route…")
                        }
                        .font(.subheadline).foregroundStyle(Theme.muted)
                    } else {
                        Text(summary(route)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
                    }
                }
                Spacer()
                Button { nav.cancelPreview() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.muted)
                }
                .accessibilityLabel("Close route")
            }
            if let s = nav.customStart {
                Label("From \(s.name)", systemImage: "mappin.circle.fill").font(.caption).foregroundStyle(Theme.muted)
            }
            routeOptions
            stopsList(route)
            if let sc = nav.planScooter, vm.savedScooters.count > 1 {
                Label("For \(sc.name)", systemImage: "scooter").font(.caption).foregroundStyle(Theme.muted)
            }
            batteryPlanner(collapsible: true)
            if nav.whatIfPercent != nil {
                Label("What-if level for planning. Navigation uses the real battery.", systemImage: "slider.horizontal.below.rectangle")
                    .font(.caption).foregroundStyle(Theme.accentText)
            }
            if vm.isReady, !vm.isDemo, !nav.planningConnected, let c = vm.currentSaved {
                Label("You're connected to \(c.name). The ride's live range check uses its battery.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(Theme.orange)
            }
            if let f = nav.forecast {
                VerdictLabel(forecast: f, metric: metric)
                RangeBar(forecast: f, reservePercent: nav.settings.reservePercent,
                         batteryPercent: planPercent, metric: metric,
                         stale: nav.usingStalePack && nav.whatIfPercent == nil)
                    .padding(.vertical, 4)
                if let trip = personalTrip(route) {
                    Label(trip.sentence(InsightUnits(metric: metric)),
                          systemImage: trip.enough ? "checkmark.seal" : "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(trip.enough ? Theme.muted : Theme.orange)
                }
                if let rt = nav.roundTripArrival {
                    LabeledContent("Round trip") {
                        Text(rt >= nav.settings.reservePercent ? "home with \(Int(rt.rounded()))%" : "not enough to get back")
                            .foregroundStyle(rt >= nav.settings.reservePercent ? Theme.text : Theme.danger)
                    }
                }
            } else {
                Label("No battery reading. Set one with the slider to check the range.", systemImage: "battery.0")
                    .foregroundStyle(Theme.muted)
            }

            if nav.canStartNavigation {
                Button {
                    picked = nil
                    nav.start()
                } label: {
                    Label(startLabel, systemImage: "location.north.line.fill").frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint((nav.forecast?.verdict.severity ?? 0) >= 2 ? Theme.danger : Theme.accent)
            } else if let s = nav.customStart {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Start becomes available when you're at \(s.name).", systemImage: "clock")
                        .font(.footnote).foregroundStyle(Theme.muted)
                    Button {
                        let dest = route.destination, stops = route.stops
                        nav.customStart = nil
                        nav.planRoute(to: dest, via: stops)
                    } label: {
                        Label("Route from my location instead", systemImage: "location.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.accentText)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                if route.choseForEnergy { Text("Picked an alternative route that uses less energy than Apple's fastest.") }
                if route.choseForHills { Text("Picked a flatter alternative to Apple's first choice.") }
                switch route.preference {
                case .bikePaths:
                    if !route.isBikeRoute {
                        if #available(iOS 26.0, *) {
                            Text("Apple Maps has no cycling directions here, so this is a road route avoiding highways where it can.")
                        } else {
                            Text("Road route avoiding highways. Bike-path routing needs iOS 26.")
                        }
                    }
                case .roads:
                    Text("Road route avoiding highways.")
                case .footpaths:
                    Text("Apple Maps walking route. Check that scooters are allowed on these paths, and watch for steps.")
                }
                if !route.hasElevation { Text("Couldn't load terrain, so hills aren't in this estimate.") }
                if let w = nav.weather { Text(weatherLine(w)) }
                Text("Terrain: AWS Terrain Tiles (Mapzen). Weather: Open-Meteo.com. Estimates, not guarantees.")
            }
            .font(.caption2)
            .foregroundStyle(Theme.dim)
        }
    }

    /// What the route prefers (bike paths, roads, paths and trails) and whether to avoid hills. Changing
    /// either plans the route again; the choice is remembered for next time.
    private var routeOptions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Prefer", selection: $nav.settings.routePreference) {
                ForEach(RoutePreference.allCases) { p in
                    Text(p.label).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Route preference")
            // Right under the choice it describes.
            Text(nav.settings.routePreference.detail).font(.caption2).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            // Label, then the switch pinned inside the panel's right edge (a plain Toggle ran slightly past it).
            HStack(spacing: 8) {
                Label("Fewer hills", systemImage: "mountain.2").font(.subheadline)
                Spacer(minLength: 8)
                Toggle("Fewer hills", isOn: $nav.settings.fewerHills)
                    .labelsHidden()
                    .tint(Theme.accent)
            }
            .padding(.trailing, 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The route's stops and destination in riding order. Drag a row's handle to reorder right away (the
    /// destination too: whatever ends up last is where the ride ends); swipe a row left to remove it.
    private func stopsList(_ route: PlannedRoute) -> some View {
        // The order being planned, so a reorder shows at once while the new route loads.
        let stops = nav.stops
        let points = stops + [nav.planDestination ?? route.destination]
        return VStack(alignment: .leading, spacing: 4) {
            if !stops.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(points.enumerated()), id: \.element) { i, item in
                        reorderableRow(item, index: i, points: points)
                    }
                }
                .frame(height: CGFloat(points.count) * Self.waypointRowHeight, alignment: .top)
                Text("Drag \(Image(systemName: "line.3.horizontal")) to reorder, swipe left to remove.")
                    .font(.caption2).foregroundStyle(Theme.dim)
            }
            if stops.count < NavigationSession.maxStops {
                Button {
                    withAnimation(.snappy) { picked = nil; addingStop = true }
                } label: {
                    Label(stops.isEmpty ? "Add a stop on the way" : "Add another stop", systemImage: "plus.circle")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.accentText)
            }
        }
    }

    private static let waypointRowHeight: CGFloat = 42

    /// Where the row being dragged would land.
    private func dragTarget(count: Int) -> Int? {
        guard let d = dragIndex else { return nil }
        return min(count - 1, max(0, d + Int((dragOffset / Self.waypointRowHeight).rounded())))
    }

    /// How far a row shifts while another one is dragged past it.
    private func shift(for i: Int, count: Int) -> CGFloat {
        guard let d = dragIndex, let t = dragTarget(count: count) else { return 0 }
        if i == d { return dragOffset }
        if d < i, i <= t { return -Self.waypointRowHeight }
        if t <= i, i < d { return Self.waypointRowHeight }
        return 0
    }

    private func reorderableRow(_ item: MKMapItem, index i: Int, points: [MKMapItem]) -> some View {
        let id = ObjectIdentifier(item)
        let dragging = dragIndex == i
        let swipe = swipedRow == id ? swipeOffset : 0
        return ZStack(alignment: .trailing) {
            // Revealed by swiping left.
            Button {
                var p = points
                p.remove(at: i)
                swipedRow = nil; swipeOffset = 0; swipeBase = 0
                nav.setWaypoints(p)
            } label: {
                Label("Remove", systemImage: "trash").labelStyle(.iconOnly)
                    .foregroundStyle(.white)
                    .frame(width: 64, height: Self.waypointRowHeight - 6)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Theme.danger))
            }
            .buttonStyle(.plain)
            .opacity(swipe < -8 ? 1 : 0)
            .accessibilityHidden(true)

            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(dragging ? Theme.accentText : Theme.dim)
                    .frame(width: 36, height: Self.waypointRowHeight)
                    .contentShape(Rectangle())
                    // Moves as soon as the finger does: no press-and-hold first.
                    // Global space: the row moves under the finger, so local coordinates would feed back
                    // into the translation and shake.
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { v in
                            if dragIndex == nil {
                                dragIndex = i; swipedRow = nil; swipeOffset = 0; swipeBase = 0
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }
                            dragOffset = v.translation.height
                        }
                        .onEnded { _ in
                            let target = dragTarget(count: points.count) ?? i
                            dragIndex = nil; dragOffset = 0
                            guard target != i else { return }
                            var p = points
                            p.move(fromOffsets: IndexSet(integer: i), toOffset: target > i ? target + 1 : target)
                            nav.setWaypoints(p)
                        })
                    .accessibilityHidden(true)
                waypointRow(item, index: i, isLast: i == points.count - 1)
            }
            .frame(height: Self.waypointRowHeight)
            .background(dragging ? Theme.raised : Theme.surface.opacity(0.001),
                        in: RoundedRectangle(cornerRadius: 10))
            .shadow(color: .black.opacity(dragging ? 0.3 : 0), radius: 6, y: 2)
            .offset(x: swipe)
            .gesture(DragGesture(minimumDistance: 18)
                .onChanged { v in
                    guard dragIndex == nil, abs(v.translation.width) > abs(v.translation.height) else { return }
                    if swipedRow != id { swipedRow = id; swipeBase = 0 }
                    swipeOffset = min(0, max(-90, swipeBase + v.translation.width))
                }
                .onEnded { v in
                    guard swipedRow == id else { return }
                    let open = swipeBase + v.translation.width < -40
                    withAnimation(.snappy) { swipeOffset = open ? -70 : 0 }
                    swipeBase = open ? -70 : 0
                    if !open { swipedRow = nil }
                })
        }
        .offset(y: shift(for: i, count: points.count))
        .zIndex(dragging ? 1 : 0)
        .animation(dragging ? nil : Animation.snappy(duration: 0.2), value: shift(for: i, count: points.count))
        .accessibilityElement(children: .combine)
        .accessibilityActions {
            if i > 0 {
                Button("Move earlier") { var p = points; p.swapAt(i, i - 1); nav.setWaypoints(p) }
            }
            if i < points.count - 1 {
                Button("Move later") { var p = points; p.swapAt(i, i + 1); nav.setWaypoints(p) }
            }
            Button("Remove") { var p = points; p.remove(at: i); nav.setWaypoints(p) }
        }
    }

    private func waypointRow(_ item: MKMapItem, index i: Int, isLast: Bool) -> some View {
        HStack(spacing: 10) {
            Group {
                if isLast {
                    Image(systemName: "flag.checkered").font(.caption.weight(.bold))
                } else {
                    Text("\(i + 1)").font(.caption.weight(.bold))
                }
            }
            .foregroundStyle(.white)
            .frame(width: 24, height: 24)
            .background(Circle().fill(isLast ? Theme.ok : Theme.blue))
            Text(item.name ?? (isLast ? "Destination" : "Stop \(i + 1)"))
                .font(.subheadline).foregroundStyle(Theme.text).lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityLabel(isLast ? "Destination: \(item.name ?? "")" : "Stop \(i + 1): \(item.name ?? "")")
    }

    private var startLabel: String {
        switch nav.forecast?.verdict.severity ?? 0 { case 2, 3: return "Start anyway"; default: return "Start" }
    }

    private func summary(_ r: PlannedRoute) -> String {
        let minutes = Int((r.path.lengthM / (nav.planCruiseKmh / 3.6) / 60).rounded())
        var parts = [NavDistance.short(r.path.lengthM, metric: metric), "\(minutes) min"]
        if !r.stops.isEmpty { parts.append(r.stops.count == 1 ? "1 stop" : "\(r.stops.count) stops") }
        if r.hasElevation {
            parts.append("↑ " + (metric ? "\(Int(r.climbM.rounded())) m" : "\(Int((r.climbM * 3.28084).rounded())) ft"))
        }
        return parts.joined(separator: " · ")
    }

    private func weatherLine(_ w: RideWeather) -> String {
        let t = metric ? "\(Int(w.airTempC.rounded()))°C" : "\(Int((w.airTempC * 9 / 5 + 32).rounded()))°F"
        let wind10 = w.windSpeedMs / WeatherService.riderHeightWindScale
        let wind = metric ? "\(Int((wind10 * 3.6).rounded())) km/h" : "\(Int((wind10 * 2.23694).rounded())) mph"
        return "Weather included: \(t), wind \(wind) from \(compass(w.windFromDeg))."
    }

    private func compass(_ deg: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return names[Int(((deg + 22.5).truncatingRemainder(dividingBy: 360)) / 45) % 8]
    }

    /// A second opinion from your own recent rides (Cruisr Intelligence), next to the route's terrain model.
    private func personalTrip(_ route: PlannedRoute) -> TripCheck? {
        guard let pct = planPercent, !vm.isDemo else { return nil }
        let report = IntelligenceReport.current(vm: vm, rides: rideStore, charges: charges, maintenance: maintenance)
        guard let range = report.range else { return nil }
        return TripCheck.check(distanceKm: route.path.lengthM / 1000, batteryPct: pct, range: range,
                               reservePct: nav.settings.reservePercent)
    }
}

/// Range settings (rider weight, speed, reserve, voice, learned consumption), opened from Navigate's toolbar.
struct RangeSettingsView: View {
    @EnvironmentObject var nav: NavigationSession
    @Environment(\.dismiss) private var dismiss

    private var metric: Bool { nav.metric }

    var body: some View {
        Form {
            Section {
                Stepper(value: Binding(get: { displayWeight }, set: { setWeight($0) }), in: weightRange, step: metric ? 1 : 5) {
                    LabeledContent("Rider + gear", value: metric ? "\(Int(displayWeight)) kg" : "\(Int(displayWeight)) lb")
                }
                Stepper(value: Binding(get: { displaySpeed }, set: { setSpeed($0) }), in: speedRange) {
                    LabeledContent("Usual cruising speed", value: "\(Int(displaySpeed)) \(Units.speedUnit(metric))")
                }
                Stepper(value: $nav.settings.reservePercent, in: 0...25) {
                    LabeledContent("Keep in reserve", value: "\(Int(nav.settings.reservePercent))%")
                }
                Stepper(value: $nav.settings.bufferPercent, in: 0...30) {
                    LabeledContent("Warn if arriving under", value: "\(Int(nav.settings.reservePercent + nav.settings.bufferPercent))%")
                }
            } footer: {
                Text("The range check is physics (weight, speed, hills, wind and battery temperature) tuned by what your own rides actually use. Cruising speed is replaced by your real pace once you're riding.")
                    + Text(verbatim: "\n\n")
                    + Text("It also follows your scooter's Range estimate setting, now \(String(localized: String.LocalizationValue(nav.rangeMode.label))): \(rangeModeNote)")
            }
            Section {
                Picker("Prefer", selection: $nav.settings.routePreference) {
                    ForEach(RoutePreference.allCases) { p in Label(p.label, systemImage: p.symbol).tag(p) }
                }
                Toggle("Fewer hills", isOn: $nav.settings.fewerHills)
            } header: {
                Text("Routes")
            } footer: {
                Text(nav.settings.routePreference.detail + " " + String(localized: "Fewer hills picks Apple's flattest alternative when it isn't much longer."))
            }
            Section {
                Toggle("Voice guidance", isOn: $nav.settings.voice)
                if nav.settings.voice {
                    Frozen(key: "\(nav.settings.voiceID)|\(voices.count)|\(bestVoiceLabel)") {
                        Picker("Voice", selection: $nav.settings.voiceID) {
                            Text(bestVoiceLabel).tag("")
                            ForEach(voices, id: \.identifier) { v in
                                Text("\(v.name) · \(VoiceGuide.qualityLabel(v))").tag(v.identifier)
                            }
                        }
                    }
                    .equatable()
                    Button { nav.previewVoice() } label: { Label("Play sample", systemImage: "speaker.wave.2") }
                }
            } footer: {
                Text("iOS doesn't let other apps use Siri's voices. For the most natural directions, download a Premium voice in Settings → Accessibility → Read & Speak → Voices, then pick it here.")
            }
            Section {
                LabeledContent("Your consumption vs. model", value: String(format: "%.2f×", nav.learnedFactor))
                Button("Reset learned consumption") { nav.resetLearning() }
            }
        }
        .navigationTitle("Range settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private var voices: [AVSpeechSynthesisVoice] { VoiceGuide.installedVoices() }
    private var bestVoiceLabel: String {
        guard let v = VoiceGuide.bestVoice() else { return "Best available" }
        return "Best available (\(v.name) · \(VoiceGuide.qualityLabel(v)))"
    }
    private var rangeModeNote: String {
        switch nav.rangeMode {
        case .theoretical: return String(localized: "the spec-sheet physics alone, ignoring what your rides have used.")
        case .actualRiding: return String(localized: "tuned by your own rides, at your cruising speed.")
        case .eco, .dMode, .sport:
            return String(localized: "planned at \(NavigationSession.speedText(nav.planCruiseKmh, metric: metric)) instead of your cruising speed.")
        }
    }
    private var weightRange: ClosedRange<Double> { metric ? 30...200 : 66...440 }
    private var speedRange: ClosedRange<Double> { metric ? 10...50 : 6...31 }
    private var displayWeight: Double { metric ? nav.settings.riderKg.rounded() : (nav.settings.riderKg * 2.20462 / 5).rounded() * 5 }
    private func setWeight(_ v: Double) { nav.settings.riderKg = metric ? v : v / 2.20462 }
    private var displaySpeed: Double { metric ? nav.settings.cruiseKmh.rounded() : (nav.settings.cruiseKmh * Units.milesPerKm).rounded() }
    private func setSpeed(_ v: Double) { nav.settings.cruiseKmh = metric ? v : v / Units.milesPerKm }
}

/// A previously chosen destination, persisted so the Navigate search shows recent places.
struct RecentPlace: Codable, Identifiable, Hashable {
    var name: String
    var subtitle: String
    var lat: Double
    var lon: Double

    var id: String { "\(name)|\(lat)|\(lon)" }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    var mapItem: MKMapItem {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = name
        return item
    }
}

/// Recent-destination store (UserDefaults, newest first, capped). No coordinates leave the device.
enum RecentSearches {
    private static let key = "nav.recentSearches"
    private static let limit = 8

    static func load() -> [RecentPlace] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let list = try? JSONDecoder().decode([RecentPlace].self, from: data) else { return [] }
        return list
    }

    static func save(_ list: [RecentPlace]) {
        if list.isEmpty { UserDefaults.standard.removeObject(forKey: key); return }
        if let data = try? JSONEncoder().encode(list) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Insert at the top, de-duplicating, keeping the most recent `limit`.
    static func add(_ p: RecentPlace) {
        var list = load().filter { $0.id != p.id }
        list.insert(p, at: 0)
        save(Array(list.prefix(limit)))
    }
}
