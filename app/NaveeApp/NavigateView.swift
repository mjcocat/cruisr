import SwiftUI
import MapKit
import AVFoundation
import NaveeCore

/// Pick a destination, see whether the charge covers it, then start turn-by-turn.
struct NavigateView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @StateObject private var search = PlaceSearch()

    private var metric: Bool { nav.metric }

    var body: some View {
        List {
            if !search.query.isEmpty { SearchResultsSection(search: search) }
            switch nav.phase {
            case .preview where nav.route != nil:
                preview(nav.route!)
            case .planning:
                Section { HStack { ProgressView(); Text("Finding a route and checking the hills…").foregroundStyle(Theme.muted) } }
            default:
                if search.query.isEmpty { searchHint }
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

    var body: some View {
        Section {
            ForEach(search.results, id: \.self) { r in
                Button {
                    dismissSearch()
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    Task {
                        if let item = await search.mapItem(for: r) {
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
