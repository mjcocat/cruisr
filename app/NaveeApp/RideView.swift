import SwiftUI
import MapKit
import CoreLocation
import NaveeCore

/// Live ride dashboard (iOS 18+): a real-time map fills the background; a frosted panel floats over it
/// with the tick-mark speedometer flanked by trip + battery stats.
///
/// Speed/distance/avg/max/trip-time come from a GPS trip tracker on a real ride (the scooter's reported
/// speed is unreliable); battery, range and odometer come from the scooter. In demo mode everything is
/// driven by the simulated scooter instead, so the dashboard still animates without moving.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @StateObject private var trip = RideTripTracker()
    // Starts following the user; after a pinch/pan the framework keeps the user's camera (no snap-back).
    @State private var camera: MapCameraPosition = .userLocation(fallback: .automatic)

    private var r: Readings { vm.readings }
    private var metric: Bool { vm.useMetric }
    private var demo: Bool { vm.isDemo }

    private func dist(_ v: Double?, _ dec: Int = 1) -> (String, String) {
        guard let v else { return ("—", "") }
        return (String(format: "%.\(dec)f", Units.distanceValue(v, metric: metric)), Units.distanceUnit(metric))
    }
    private func spd(_ v: Double?) -> (String, String) {
        guard let v else { return ("—", "") }
        return (String(format: "%.0f", Units.speedValue(v, metric: metric)), Units.speedUnit(metric))
    }

    // Source switch: simulated scooter in demo, GPS tracker on a real ride.
    private var dialKmh: Double { demo ? (r.speedKmh ?? 0) : trip.speedKmh }
    private var distanceTile: (String, String) { dist(demo ? r.tripKm : trip.distanceKm) }
    private var avgTile: (String, String) { spd(demo ? r.avgSpeedKmh : trip.avgSpeedKmh) }
    private var maxTile: (String, String) { spd(demo ? r.maxSpeedKmh : trip.maxSpeedKmh) }
    private var tripTile: (String, String) {
        if demo {
            guard let m = r.tripMinutes else { return ("—", "") }
            return m >= 60 ? (String(format: "%d:%02d", m / 60, m % 60), "h") : ("\(m)", "min")
        }
        let s = trip.tripSeconds
        if s >= 3600 { return (String(format: "%d:%02d", s / 3600, (s % 3600) / 60), "h") }
        return (String(format: "%d:%02d", s / 60, s % 60), "")   // mm:ss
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
        .onAppear { trip.start() }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 14) {
                    tile("DISTANCE", distanceTile, align: .leading)
                    tile("AVG", avgTile, align: .leading)
                    tile("TRIP", tripTile, align: .leading)
                }
                .frame(maxWidth: .infinity)

                SpeedGauge(speedKmh: dialKmh, maxKmh: Double(r.maxSpeedRaw ?? 40), metric: metric)
                    .frame(width: 150, height: 150)

                VStack(alignment: .trailing, spacing: 14) {
                    tile("BATTERY", (r.batteryPercent.map { "\($0)" } ?? "—", r.batteryPercent == nil ? "" : "%"),
                         accent: true, align: .trailing)
                    tile("MAX", maxTile, align: .trailing)
                    tile("RANGE LEFT", dist(r.remainingRangeKm, 0), align: .trailing)
                }
                .frame(maxWidth: .infinity)
            }

            HStack(spacing: 8) {
                let odo = dist(r.odometerKm)
                Text("ODOMETER").font(.caption2).tracking(0.8).foregroundStyle(Theme.dim)
                Text("\(odo.0) \(odo.1)").font(.caption).foregroundStyle(Theme.muted)
                Spacer()
                if demo {
                    Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                        .tint(Theme.accent).font(.subheadline).fixedSize()
                } else {
                    Button { trip.reset() } label: {
                        Label("Reset trip", systemImage: "arrow.counterclockwise")
                    }
                    .font(.subheadline).tint(Theme.accent)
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

    private func tile(_ label: String, _ value: (String, String), accent: Bool = false,
                      align: HorizontalAlignment = .center) -> some View {
        VStack(alignment: align, spacing: 2) {
            Text(label).font(.caption2).tracking(0.8).foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.0).font(.system(.title3, design: .rounded)).fontWeight(.semibold)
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

/// GPS trip tracker: accumulates distance, moving time, max and current speed from the phone's GPS while
/// the ride screen is open. Noise is filtered by requiring a usable fix and real movement, so a parked
/// scooter doesn't rack up drift. All figures are km / km·h; the view converts to the user's units.
final class RideTripTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    @Published var speedKmh: Double = 0
    @Published var maxSpeedKmh: Double = 0
    @Published var distanceKm: Double = 0
    @Published var tripSeconds: Int = 0

    private var lastLoc: CLLocation?
    private var lastStamp: Date?
    private var movingSeconds: Double = 0

    /// Moving-average: trip distance over time actually spent moving (stops excluded).
    var avgSpeedKmh: Double { movingSeconds > 0 ? distanceKm / (movingSeconds / 3600) : 0 }

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .otherNavigation
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        manager.startUpdatingLocation()
    }

    func reset() {
        distanceKm = 0; maxSpeedKmh = 0; tripSeconds = 0
        movingSeconds = 0; lastLoc = nil; lastStamp = nil; speedKmh = 0
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let loc = locs.last,
              loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 30 else { return }

        let s = loc.speed >= 0 ? loc.speed * 3.6 : 0      // m/s -> km/h; negative = unmeasured
        speedKmh = s
        if s > maxSpeedKmh { maxSpeedKmh = s }

        let moving = s > 1.0                               // ignore GPS jitter when essentially stopped
        if let last = lastLoc, moving {
            let d = loc.distance(from: last)               // metres
            if d >= 2 { distanceKm += d / 1000 }
        }
        if let lt = lastStamp, moving {
            let dt = loc.timestamp.timeIntervalSince(lt)
            if dt > 0, dt < 10 { movingSeconds += dt; tripSeconds = Int(movingSeconds) }
        }
        lastLoc = loc
        lastStamp = loc.timestamp
    }
}
