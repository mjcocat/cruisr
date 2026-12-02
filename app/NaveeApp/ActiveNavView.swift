import SwiftUI
import MapKit
import NaveeCore

/// Full-screen turn-by-turn: maneuver card on top, map in the middle, energy panel at the bottom.
/// Presented from the app root so a Bluetooth hiccup can't tear it down mid-ride.
struct ActiveNavView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var nav: NavigationSession
    @State private var confirmEnd = false
    @AppStorage("nav.mapMode") private var mapModeRaw = NavMapMode.perspective.rawValue
    @AppStorage("nav.satellite") private var satellite = false

    private var mapMode: NavMapMode { NavMapMode(rawValue: mapModeRaw) ?? .perspective }

    private var metric: Bool { nav.metric }

    var body: some View {
        ZStack(alignment: .top) {
            if let route = nav.route {
                RouteMapView(path: route.path,
                             emptyAtM: emptyAt,
                             destination: route.destination.placemark.coordinate,
                             mode: mapMode,
                             rider: nav.riderCoordinate,
                             showRiderMarker: vm.isDemo,
                             headingDeg: route.path.bearing(atDistance: nav.progressM),
                             progressM: nav.progressM,
                             satellite: satellite)
                    .ignoresSafeArea()
            }

            VStack(spacing: 10) {
                maneuverCard
                if let b = nav.banner { bannerView(b).transition(.move(edge: .top).combined(with: .opacity)) }
                HStack { Spacer(); mapViewMenu }
                Spacer()
                energyPanel
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: nav.banner)
        }
        .background(Theme.bg)
        .preferredColorScheme(.dark)
        .confirmationDialog("End navigation?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End", role: .destructive) { nav.end() }
        }
    }

    /// Absolute route distance where the pack runs out, if before the destination.
    private var emptyAt: Double? {
        guard let f = nav.forecast, f.rangeToEmptyM < f.remainingM else { return nil }
        return nav.progressM + f.rangeToEmptyM
    }

    // MARK: Map view

    /// Floating button: pick 3D / 2D heading-up / 2D north-up / overview, and satellite imagery.
    private var mapViewMenu: some View {
        Menu {
            Picker("Map view", selection: $mapModeRaw) {
                ForEach(NavMapMode.allCases) { m in
                    Label(m.label, systemImage: m.symbol).tag(m.rawValue)
                }
            }
            Toggle(isOn: $satellite) { Label("Satellite", systemImage: "globe.americas.fill") }
        } label: {
            Image(systemName: mapMode.symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.text)
                .frame(width: 48, height: 48)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Theme.outline.opacity(0.6)))
        }
        .accessibilityLabel("Map view: \(mapMode.label)")
    }

    // MARK: Maneuver

    @ViewBuilder
    private var maneuverCard: some View {
        if nav.phase == .arrived {
            HStack(spacing: 14) {
                Image(systemName: "flag.checkered").font(.system(size: 34, weight: .semibold))
                VStack(alignment: .leading) {
                    Text("You've arrived").font(.title2.weight(.bold))
                    if let p = vm.readings.batteryPercent { Text("Battery \(p)%").foregroundStyle(Theme.muted) }
                }
                Spacer()
            }
            .navCard()
        } else if let route = nav.route, let g = nav.guidance, g.nextStepIndex < route.steps.count {
            let step = route.steps[g.nextStepIndex]
            HStack(spacing: 14) {
                Image(systemName: step.kind.symbolName)
                    .font(.system(size: 40, weight: .bold))
                    .frame(width: 54)
                VStack(alignment: .leading, spacing: 2) {
                    Text(NavDistance.short(g.distanceToNextM, metric: metric))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold)).monospacedDigit()
                    Text(step.instruction).font(.headline).lineLimit(2).foregroundStyle(Theme.text.opacity(0.9))
                }
                Spacer(minLength: 0)
            }
            .navCard(tint: Theme.ok.opacity(0.25))
        } else if let route = nav.route, let first = route.steps.first {
            HStack(spacing: 14) {
                Image(systemName: "location.north.line.fill").font(.system(size: 34, weight: .bold))
                Text(first.instruction).font(.headline)
                Spacer()
            }
            .navCard()
        }
    }

    private func bannerView(_ b: RangeBanner) -> some View {
        let color: Color = b.severity >= 2 ? Theme.danger : (b.severity == 1 ? Theme.orange : Theme.ok)
        let icon = b.severity >= 3 ? "bolt.slash.fill" : (b.severity == 2 ? "tortoise.fill" : (b.severity == 1 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"))
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.title).font(.subheadline.weight(.bold))
                Text(b.detail).font(.footnote).foregroundStyle(Theme.text.opacity(0.85))
            }
            Spacer(minLength: 0)
            Button { nav.dismissBanner() } label: { Image(systemName: "xmark").font(.footnote.weight(.bold)) }
                .foregroundStyle(Theme.muted)
        }
        .navCard(tint: color.opacity(0.18))
    }

    // MARK: Energy panel

    private var energyPanel: some View {
        VStack(spacing: 12) {
            RangeBar(forecast: nav.forecast, reservePercent: nav.settings.reservePercent,
                     batteryPercent: vm.readings.batteryPercent.map(Double.init), metric: metric, stale: nav.usingStalePack,
                     progressM: nav.progressM)

            HStack(alignment: .bottom) {
                stat(eta, "arrival")
                Spacer()
                stat(nav.guidance.map { NavDistance.short($0.remainingM, metric: metric) } ?? "—", "to go")
                Spacer()
                stat(Units.speed(vm.readings.speedKmh, metric: metric, decimals: 0) ?? "—", "speed")
                Spacer()
                stat(vm.readings.batteryPercent.map { "\($0)%" } ?? "—", "battery")
            }

            HStack {
                if let f = nav.forecast { VerdictLabel(forecast: f, metric: metric).font(.footnote) }
                Spacer()
                Button(nav.phase == .arrived ? "Done" : "End") {
                    if nav.phase == .arrived { nav.end() } else { confirmEnd = true }
                }
                .buttonStyle(.borderedProminent)
                .tint(nav.phase == .arrived ? Theme.ok : Theme.accent)
            }
        }
        .navCard()
    }

    private var eta: String {
        guard let g = nav.guidance else { return "—" }
        let kmh = max(8, nav.liveCruiseKmh ?? nav.settings.cruiseKmh)
        let date = Date().addingTimeInterval(g.remainingM / (kmh / 3.6))
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 1) {
            Text(value).font(.system(.headline, design: .rounded)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(Theme.muted)
        }
    }
}

private extension View {
    /// Frosted rounded card used for the floating nav panels.
    func navCard(tint: Color = .clear) -> some View {
        self.padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.outline.opacity(0.6)))
    }
}
