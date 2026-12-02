import SwiftUI
import MapKit
import CoreLocation
import NaveeCore

/// Live ride dashboard (iOS 18+): a real-time map fills the background; a frosted panel floats over it
/// with the tick-mark speedometer flanked by trip + battery stats. The dial reads the phone's GPS speed
/// (the scooter's reported speed is unreliable); battery, range and odometer come from the scooter.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @StateObject private var loc = RideLocationManager()
    // Starts following the user; after a pinch/pan the framework keeps the user's camera (no snap-back).
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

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
            Map(position: $camera) {
                UserAnnotation()
            }
            .mapControls {
                MapUserLocationButton()
                MapCompass()
            }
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
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 14) {
                    tile("DISTANCE", dist(r.tripKm), align: .leading)
                    tile("AVG", spd(r.avgSpeedKmh), align: .leading)
                    tile("TRIP", tripTime, align: .leading)
                }
                .frame(maxWidth: .infinity)

                SpeedGauge(speedKmh: loc.speedKmh ?? 0, maxKmh: Double(r.maxSpeedRaw ?? 40), metric: metric)
                    .frame(width: 150, height: 150)

                VStack(alignment: .trailing, spacing: 14) {
                    tile("BATTERY", (r.batteryPercent.map { "\($0)" } ?? "—", r.batteryPercent == nil ? "" : "%"),
                         accent: true, align: .trailing)
                    tile("MAX", spd(r.maxSpeedKmh), align: .trailing)
                    tile("RANGE LEFT", dist(r.remainingRangeKm, 0), align: .trailing)
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 8) {
                let odo = dist(r.odometerKm)
                Text("ODOMETER").font(.caption2).tracking(0.8).foregroundStyle(Theme.dim)
                Text("\(odo.0) \(odo.1)").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                if vm.isDemo {
                    Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                        .tint(Theme.accent).font(.subheadline).fixedSize()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous))
        .overlay(
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26, style: .continuous)
                .strokeBorder(Theme.outline.opacity(0.5), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.35), radius: 14, y: -4)
    }

    /// One compact stat: small-caps label, value, small unit, aligned to flank the gauge.
    private func tile(_ label: String, _ value: (String, String), accent: Bool = false,
                      align: HorizontalAlignment = .center) -> some View {
        VStack(alignment: align, spacing: 2) {
            Text(label)
                .font(.caption2).tracking(0.8)
                .foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.0)
                    .font(.system(.title3, design: .rounded)).fontWeight(.semibold)
                    .foregroundStyle(accent ? Theme.accentText : Theme.text)
                if !value.1.isEmpty {
                    Text(value.1).font(.caption2).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity,
               alignment: align == .leading ? .leading : (align == .trailing ? .trailing : .center))
    }
}

/// GPS tracker for the ride dial: requests when-in-use permission and publishes the phone's speed in
/// km/h. CLLocation.speed is metres/second and is negative when the fix can't measure it.
final class RideLocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    @Published var speedKmh: Double? = nil

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let s = locs.last?.speed else { return }
        speedKmh = s >= 0 ? s * 3.6 : 0
    }
}
