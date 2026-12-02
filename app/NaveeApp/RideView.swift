import SwiftUI
import NaveeCore

/// Live ride screen: a speedometer and the trip stats. In demo mode a Ride toggle drives the motion.
struct RideView: View {
    @EnvironmentObject var vm: ScooterViewModel

    private var r: Readings { vm.readings }
    private func km(_ v: Double?) -> String { v.map { String(format: "%.1f km", $0) } ?? "—" }
    private func kmh(_ v: Double?) -> String { v.map { String(format: "%.0f km/h", $0) } ?? "—" }

    var body: some View {
        List {
            Section {
                SpeedGauge(speedKmh: r.speedKmh ?? 0, maxKmh: Double(r.maxSpeedRaw ?? 40))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .listRowBackground(Color.clear)
            }

            if vm.isDemo {
                Section {
                    Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                } footer: {
                    Text("Simulated ride — watch the speed, trip and battery move.")
                }
            }

            Section("This trip") {
                LabeledContent("Distance", value: km(r.tripKm))
                LabeledContent("Time", value: r.tripMinutes.map { "\($0) min" } ?? "—")
                LabeledContent("Average", value: kmh(r.avgSpeedKmh))
                LabeledContent("Top speed", value: kmh(r.maxSpeedKmh))
            }

            Section("Lifetime") {
                LabeledContent("Odometer", value: km(r.odometerKm))
            }
        }
        .navigationTitle("Ride")
        .navigationBarTitleDisplayMode(.inline)
    }
}
