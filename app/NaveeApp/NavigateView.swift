import SwiftUI
import MapKit
import AVFoundation
import NaveeCore

/// Pick a destination, see whether the charge covers it, then start turn-by-turn.
struct NavigateView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore
    @StateObject private var search = PlaceSearch()
    @State private var recents = RecentSearches.load()

    private var metric: Bool { nav.metric }

    var body: some View {
        List {
            if !search.query.isEmpty {
                SearchResultsSection(search: search) { recordRecent($0) }
            }
            switch nav.phase {
            case .preview where nav.route != nil:
                preview(nav.route!)
            case .planning:
                Section { HStack { ProgressView(); Text("Finding a route and checking the hills…").foregroundStyle(Theme.muted) } }
            default:
                if search.query.isEmpty {
                    recentsSection
                    searchHint
                }
            }
            if let e = nav.error {
                Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.orange) }
            }
            settingsSection
        }
        .navigationTitle("Navigate")
        .navigationBarTitleDisplayMode(.inline)
        // The system search bar owns its own text field and focus, so live updates elsewhere on this screen
        // (battery, GPS) can't knock the keyboard out of it.
        .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Where to?")
        .autocorrectionDisabled()
        .onAppear {
            nav.requestLocation()
            if let c = nav.bestKnownOrigin { search.setRegion(around: c) }
        }
        .onDisappear { nav.stopLocationIfIdle() }
    }

    // MARK: Search

    private func recordRecent(_ p: RecentPlace) {
        RecentSearches.add(p)
        recents = RecentSearches.load()
    }

    /// Recently chosen destinations, shown under the search bar before anything is typed. Tap to re-plan.
    @ViewBuilder private var recentsSection: some View {
        if !recents.isEmpty {
            Section {
                ForEach(recents) { p in
                    Button {
                        recordRecent(p)   // bump to top
                        nav.plan(to: p.mapItem)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Theme.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).foregroundStyle(Theme.text)
                                if !p.subtitle.isEmpty {
                                    Text(p.subtitle).font(.caption).foregroundStyle(Theme.muted)
                                }
                            }
                        }
                    }
                }
                .onDelete { idx in
                    recents.remove(atOffsets: idx)
                    RecentSearches.save(recents)
                }
            } header: {
                HStack {
                    Text("Recent")
                    Spacer()
                    Button("Clear") { recents = []; RecentSearches.save([]) }
                        .font(.caption).textCase(nil)
                }
            }
        }
    }

    /// Shown under the search bar before anything is typed. Deliberately not search-shaped.
    @ViewBuilder private var searchHint: some View {
        if vm.readings.batteryPercent == nil {
            Section {
                Label("Connect the scooter (or use demo mode) so the range check has a battery reading.",
                      systemImage: "battery.0")
                    .font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    // MARK: Preview

    @ViewBuilder
    private func preview(_ route: PlannedRoute) -> some View {
        Section {
            RouteMapView(path: route.path, emptyAtM: nav.forecast.flatMap { $0.rangeToEmptyM < $0.remainingM ? $0.rangeToEmptyM : nil },
                         destination: route.destination.placemark.coordinate)
                .frame(height: 260)
                .listRowInsets(EdgeInsets())
        }

        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text(route.name).font(.headline)
                Text(summary(route)).font(.subheadline).foregroundStyle(Theme.muted).monospacedDigit()
            }
            if let f = nav.forecast {
                VerdictLabel(forecast: f, metric: metric)
                RangeBar(forecast: f, reservePercent: nav.settings.reservePercent,
                         batteryPercent: vm.readings.batteryPercent.map(Double.init), metric: metric, stale: nav.usingStalePack)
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
                Label("No battery reading — range check unavailable", systemImage: "battery.0").foregroundStyle(Theme.muted)
            }

            Button {
                nav.start()
            } label: {
                Label(startLabel, systemImage: "location.north.line.fill").frame(maxWidth: .infinity).fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .tint((nav.forecast?.verdict.severity ?? 0) >= 2 ? Theme.danger : Theme.accent)

            Button("Choose a different destination", role: .cancel) { nav.cancelPreview() }
                .frame(maxWidth: .infinity)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if route.choseForEnergy { Text("Picked an alternative route that uses less energy than Apple's fastest.") }
                if !route.isBikeRoute { Text("Road route avoiding highways — bike-path routing needs iOS 26.") }
                if !route.hasElevation { Text("Couldn't load terrain, so hills aren't in this estimate.") }
                if let w = nav.weather { Text(weatherLine(w)) }
                Text("Terrain and weather: Open-Meteo.com (Copernicus DEM). Estimates, not guarantees.")
            }
        }
    }

    private var startLabel: String {
        switch nav.forecast?.verdict.severity ?? 0 { case 2, 3: return "Start anyway"; default: return "Start" }
    }

    private func summary(_ r: PlannedRoute) -> String {
        let minutes = Int((r.path.lengthM / (nav.settings.cruiseKmh / 3.6) / 60).rounded())
        var parts = [NavDistance.short(r.path.lengthM, metric: metric), "\(minutes) min"]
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

    // MARK: Settings

    /// A second opinion from your own recent rides (Cruisr Intelligence), next to the route's terrain model.
    private func personalTrip(_ route: PlannedRoute) -> TripCheck? {
        guard let pct = vm.readings.batteryPercent, !vm.isDemo else { return nil }
        let report = IntelligenceReport.current(vm: vm, rides: rideStore, charges: charges, maintenance: maintenance)
        guard let range = report.range else { return nil }
        return TripCheck.check(distanceKm: route.path.lengthM / 1000, batteryPct: Double(pct), range: range,
                               reservePct: nav.settings.reservePercent)
    }

    private var settingsSection: some View {
        Section {
            DisclosureGroup("Range settings") {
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
                Toggle("Voice guidance", isOn: $nav.settings.voice)
                if nav.settings.voice {
                    Picker("Voice", selection: $nav.settings.voiceID) {
                        Text(bestVoiceLabel).tag("")
                        ForEach(voices, id: \.identifier) { v in
                            Text("\(v.name) · \(VoiceGuide.qualityLabel(v))").tag(v.identifier)
                        }
                    }
                    Button { nav.previewVoice() } label: { Label("Play sample", systemImage: "speaker.wave.2") }
                }
                LabeledContent("Your consumption vs. model", value: String(format: "%.2f×", nav.learnedFactor))
                Button("Reset learned consumption") { nav.resetLearning() }
            }
        } footer: {
            Text("The range check is physics — weight, speed, hills, wind and battery temperature — tuned by what your own rides actually use. Cruising speed is replaced by your real pace once you're riding.\n\niOS doesn't let other apps use Siri's voices. For the most natural directions, download a Premium voice in Settings → Accessibility → Read & Speak → Voices, then pick it here.")
        }
    }

    private var voices: [AVSpeechSynthesisVoice] { VoiceGuide.installedVoices() }
    private var bestVoiceLabel: String {
        guard let v = VoiceGuide.bestVoice() else { return "Best available" }
        return "Best available (\(v.name) · \(VoiceGuide.qualityLabel(v)))"
    }
    private var weightRange: ClosedRange<Double> { metric ? 30...200 : 66...440 }
    private var speedRange: ClosedRange<Double> { metric ? 10...50 : 6...31 }
    private var displayWeight: Double { metric ? nav.settings.riderKg.rounded() : (nav.settings.riderKg * 2.20462 / 5).rounded() * 5 }
    private func setWeight(_ v: Double) { nav.settings.riderKg = metric ? v : v / 2.20462 }
    private var displaySpeed: Double { metric ? nav.settings.cruiseKmh.rounded() : (nav.settings.cruiseKmh * Units.milesPerKm).rounded() }
    private func setSpeed(_ v: Double) { nav.settings.cruiseKmh = metric ? v : v / Units.milesPerKm }
}

/// Search suggestions. A separate view so it can read `dismissSearch` (only available *inside* a
/// `.searchable` view): picking a place closes the search and drops the keyboard.
private struct SearchResultsSection: View {
    @ObservedObject var search: PlaceSearch
    @EnvironmentObject var nav: NavigationSession
    @Environment(\.dismissSearch) private var dismissSearch
    var onPick: (RecentPlace) -> Void

    var body: some View {
        Section {
            ForEach(search.results, id: \.self) { r in
                Button {
                    dismissSearch()
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task {
                        if let item = await search.mapItem(for: r) {
                            let c = item.placemark.coordinate
                            onPick(RecentPlace(name: item.name ?? r.title, subtitle: r.subtitle,
                                               lat: c.latitude, lon: c.longitude))
                            search.query = ""
                            nav.plan(to: item)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.title).foregroundStyle(Theme.text)
                        if !r.subtitle.isEmpty { Text(r.subtitle).font(.caption).foregroundStyle(Theme.muted) }
                    }
                }
            }
        }
    }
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
