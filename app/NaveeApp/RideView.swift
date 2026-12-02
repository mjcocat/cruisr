import SwiftUI
import NaveeCore

/// Live ride dashboard: a tick-mark speedometer over a grid of trip + battery stat tiles, laid out like a
/// ride-tracker. In demo mode a Ride toggle drives the motion. Keeps the Volt dark/red palette.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel

    private var r: Readings { vm.readings }
    private var metric: Bool { vm.useMetric }

    // Each stat returns a big value + small unit so the tiles can size them separately.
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
        ScrollView {
            VStack(spacing: 16) {
                // The dashboard card: gauge + stat grid, echoing a ride-tracker's bottom sheet.
                VStack(spacing: 20) {
                    SpeedGauge(speedKmh: r.speedKmh ?? 0, maxKmh: Double(r.maxSpeedRaw ?? 40), metric: metric)
                        .frame(height: 250)
                        .padding(.top, 4)

                    VStack(spacing: 18) {
                        HStack(spacing: 12) {
                            tile("DISTANCE", dist(r.tripKm))
                            tile("AVG SPEED", spd(r.avgSpeedKmh))
                            tile("MAX SPEED", spd(r.maxSpeedKmh))
                        }
                        HStack(spacing: 12) {
                            tile("BATTERY", (r.batteryPercent.map { "\($0)" } ?? "—", r.batteryPercent == nil ? "" : "%"),
                                 accent: true)
                            tile("RANGE", dist(r.remainingRangeKm, 0))
                            tile("TRIP TIME", tripTime)
                        }
                    }
                }
                .padding(22)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 28, style: .continuous))

                if vm.isDemo {
                    Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                        .tint(Theme.accent)
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
                }

                HStack {
                    Text("Odometer").font(.footnote).foregroundStyle(Theme.dim)
                    Spacer()
                    let odo = dist(r.odometerKm)
                    Text("\(odo.0) \(odo.1)").font(.footnote).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 6)
            }
            .padding(16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle("Ride")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One stat tile: small caps label, big value, small unit — like the reference's DISTANCE / AVG tiles.
    private func tile(_ label: String, _ value: (String, String), accent: Bool = false) -> some View {
        VStack(spacing: 5) {
            Text(label)
                .font(.caption2).tracking(1.2)
                .foregroundStyle(Theme.dim)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value.0)
                    .font(.system(.title2, design: .rounded)).fontWeight(.semibold)
                    .foregroundStyle(accent ? Theme.accentText : Theme.text)
                if !value.1.isEmpty {
                    Text(value.1).font(.footnote).foregroundStyle(Theme.muted)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }
}
