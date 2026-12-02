import SwiftUI
import MapKit
import CoreLocation
import NaveeCore

/// Live ride dashboard: a real-time map fills the background while a compact bottom panel holds the
/// tick-mark speedometer and trip + battery stats. Speed/trip come from the scooter over BLE; the map
/// shows the phone's GPS position. Keeps the Volt dark/red palette.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @StateObject private var loc = RideLocationManager()

    private var r: Readings { vm.readings }
    private var metric: Bool { vm.useMetric }

    private func dist(_ v: Double?, _ dec: Int = 1) -> (String, String) {
        guard let v else { return ("—", "") }
        return (String(format: "%.\(dec)f", Units.distanceValue(v, metric: metric)), Units.distanceUnit(metric))
    }
    private func spd(_ v: Double?) -> (String, String) {
        guard let v else { return ("—", "") }
        return (String(format: "%.0f", Units.speedValue(v, metric: metric)), Units.speedUnit(metric))
    }
    private var tripTime: (String, String) {
        guard let m = r.tripMinutes else { return ("—", "") }
        return m >= 60 ? (String(format: "%d:%02d", m / 60, m % 60), "h") : ("\(m)", "min")
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(coordinateRegion: $loc.region,
                showsUserLocation: true,
                userTrackingMode: .constant(.follow))
                .ignoresSafeArea()

            panel
        }
        .navigationTitle("Ride")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { loc.start() }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            SpeedGauge(speedKmh: r.speedKmh ?? 0, maxKmh: Double(r.maxSpeedRaw ?? 40), metric: metric)
                .frame(height: 148)

            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    tile("DISTANCE", dist(r.tripKm))
                    tile("AVG", spd(r.avgSpeedKmh))
                    tile("MAX", spd(r.maxSpeedKmh))
                }
                HStack(spacing: 10) {
                    tile("BATTERY", (r.batteryPercent.map { "\($0)" } ?? "—", r.batteryPercent == nil ? "" : "%"), accent: true)
                    tile("RANGE", dist(r.remainingRangeKm, 0))
                    tile("TRIP TIME", tripTime)
                }
            }

            if vm.isDemo {
                Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                    .tint(Theme.accent)
                    .font(.subheadline)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(Theme.surface.opacity(0.95))
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
        .overlay(
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                .strokeBorder(Theme.outline.opacity(0.6), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.4), radius: 12, y: -4)
    }

    /// One compact stat: small-caps label, value, small unit.
    private func tile(_ label: String, _ value: (String, String), accent: Bool = false) -> some View {
        VStack(spacing: 3) {
            Text(label)
                .font(.caption2).tracking(1)
                .foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.0)
                    .font(.system(.title3, design: .rounded)).fontWeight(.semibold)
                    .foregroundStyle(accent ? Theme.accentText : Theme.text)
                if !value.1.isEmpty {
                    Text(value.1).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// Minimal CoreLocation wrapper: asks for when-in-use permission and keeps a region centered on the
/// phone. The Map follows the user dot once authorized; until then it shows this default region.
@MainActor
final class RideLocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var region = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.9742, longitude: -88.0407),
        span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006))

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let c = locs.last?.coordinate else { return }
        Task { @MainActor in
            region = MKCoordinateRegion(center: c, span: region.span)
        }
    }
}
