import SwiftUI
import MapKit
import CoreLocation
import NaveeCore

/// Live ride dashboard (iOS 18+): the shared navigation map fills the background (same framing modes and
/// satellite toggle as turn-by-turn), with a frosted panel of trip + battery stats floating over it.
///
/// Speed/distance/avg/max/trip-time come from a GPS trip tracker on a real ride (the scooter's reported
/// speed is unreliable); battery, range and odometer come from the scooter. In demo mode the dashboard is
/// driven by the simulated scooter so it still animates without moving; the map always shows real GPS.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var recorder: RideRecorder
    @Environment(\.dismiss) private var dismiss
    @StateObject private var trip = RideTripTracker()
    @State private var savedRide: SavedRide?
    @State private var confirmStop = false

    struct SavedRide: Identifiable { let id: String }

    @AppStorage("nav.mapMode") private var mapModeRaw = NavMapMode.perspective.rawValue
    @AppStorage("nav.satellite") private var satellite = false
    @State private var recenter = 0

    private var mapMode: NavMapMode { NavMapMode(rawValue: mapModeRaw) ?? .perspective }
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
            RouteMapView(mode: mapMode,
                         rider: trip.coordinate,
                         headingDeg: trip.headingDeg,
                         satellite: satellite,
                         recenterTick: recenter)
                .ignoresSafeArea()

            // Floating controls — placed inside the safe area so nothing hides under the status bar.
            VStack {
                HStack(alignment: .top) {
                    circleButton("chevron.left", size: 44) { dismiss() }
                    Spacer()
                    VStack(spacing: 10) {
                        MapModeButton(mapModeRaw: $mapModeRaw, satellite: $satellite,
                                      modes: [.perspective, .headingUp, .northUp])
                        circleButton("location.fill", size: 48) { recenter += 1 }
                    }
                }
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            panel
        }
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .sheet(item: $savedRide) { ride in
            NavigationStack {
                RideDetailView(rideID: ride.id)
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button("Done") { savedRide = nil } } }
            }
        }
        .confirmationDialog("Finish this ride?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Save ride") { if let id = recorder.finish() { savedRide = SavedRide(id: id) } }
            Button("Discard ride", role: .destructive) { recorder.discard() }
            Button("Keep recording", role: .cancel) {}
        }
        .onChange(of: recorder.finishedRideID) { _, id in
            // An automatic finish while this screen is open shows the ride too.
            if let id, savedRide == nil { savedRide = SavedRide(id: id) }
            recorder.finishedRideID = nil
        }
        .onDisappear { trip.stop() }
        .onAppear {
            trip.start()
            if mapMode == .overview { mapModeRaw = NavMapMode.perspective.rawValue }  // not offered on Ride
        }
    }

    private func circleButton(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(Theme.text)
                .frame(width: size, height: size)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Theme.outline.opacity(0.6)))
        }
    }

    private var panel: some View {
        VStack(spacing: 12) {
            recordBar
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

    /// Start / pause / finish recording, with the live recording time and distance.
    @ViewBuilder private var recordBar: some View {
        switch recorder.state {
        case .idle:
            Button { recorder.start() } label: {
                HStack(spacing: 8) {
                    Circle().fill(Theme.danger).frame(width: 12, height: 12)
                    Text("Record ride").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.text)
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Theme.raised.opacity(0.9), in: Capsule())
            }
            .buttonStyle(.plain)
        case .recording, .paused:
            HStack(spacing: 10) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack(spacing: 8) {
                        Circle().fill(recorder.state == .paused ? Theme.orange : Theme.danger).frame(width: 10, height: 10)
                            .opacity(recorder.state == .recording ? 1 : 0.8)
                        Text(recorder.state == .paused ? "PAUSED" : "REC").font(.caption.weight(.bold)).tracking(0.8)
                        Text(RideFormat.duration(recorder.elapsedS)).font(.subheadline.monospacedDigit().weight(.semibold))
                        Text(Units.distance(recorder.distanceKm, metric: metric, decimals: 2) ?? "")
                            .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(Theme.text)
                }
                Spacer()
                Button { recorder.state == .paused ? recorder.resume() : recorder.pause() } label: {
                    Image(systemName: recorder.state == .paused ? "play.fill" : "pause.fill")
                        .frame(width: 40, height: 34).background(Theme.raised, in: Capsule())
                }
                .accessibilityLabel(recorder.state == .paused ? "Resume recording" : "Pause recording")
                Button { confirmStop = true } label: {
                    Image(systemName: "stop.fill").foregroundStyle(Theme.danger)
                        .frame(width: 40, height: 34).background(Theme.raised, in: Capsule())
                }
                .accessibilityLabel("Finish ride")
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.text)
        }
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

/// GPS trip tracker for the Ride page: accumulates distance, moving time, max and current speed, and
/// exposes the rider's coordinate + heading for the map. Noise is filtered by requiring a usable fix and
/// real movement, and the max speed ignores untrustworthy or implausible GPS spikes.
final class RideTripTracker: NSObject, ObservableObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()

    @Published var speedKmh: Double = 0
    @Published var maxSpeedKmh: Double = 0
    @Published var distanceKm: Double = 0
    @Published var tripSeconds: Int = 0
    @Published var coordinate: CLLocationCoordinate2D?
    @Published var headingDeg: Double?

    private var lastLoc: CLLocation?
    private var lastStamp: Date?
    private var movingSeconds: Double = 0

    /// A scooter won't exceed this; readings above it are GPS spikes and are ignored for the dial and max.
    private let plausibleMaxKmh = 80.0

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

    /// GPS only while the ride screen is on screen (the recorder has its own for the ride itself).
    func stop() { manager.stopUpdatingLocation() }

    deinit { manager.stopUpdatingLocation() }

    func reset() {
        distanceKm = 0; maxSpeedKmh = 0; tripSeconds = 0
        movingSeconds = 0; lastLoc = nil; lastStamp = nil; speedKmh = 0
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard let loc = locs.last else { return }

        coordinate = loc.coordinate
        if loc.course >= 0 { headingDeg = loc.course }

        // Need a usable positional fix for distance work.
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 30 else { return }

        let raw = loc.speed >= 0 ? loc.speed * 3.6 : 0        // m/s -> km/h; negative = unmeasured
        // Trust the speed only with a good speed-accuracy and within a plausible range — this is the
        // max-speed smoothing: one bad fix can't set a bogus Max or jolt the dial.
        let trustworthy = loc.speedAccuracy >= 0 && loc.speedAccuracy < 3 && raw <= plausibleMaxKmh
        if trustworthy || raw == 0 { speedKmh = raw }
        if trustworthy, raw > maxSpeedKmh { maxSpeedKmh = raw }

        let moving = speedKmh > 1.0                            // ignore GPS jitter when essentially stopped
        if let last = lastLoc, moving {
            let d = loc.distance(from: last)                   // metres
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
