import SwiftUI
import NaveeCore

/// Ride history: totals, then every ride by month with its route outline coloured by speed.
struct RidesListView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var store: RideStore
    @State private var pendingDelete: RideSummary?

    private var metric: Bool { vm.useMetric }

    private var byMonth: [(String, [RideSummary])] {
        let f = DateFormatter(); f.dateFormat = "LLLL yyyy"
        var groups: [(String, [RideSummary])] = []
        for r in store.summaries {
            let key = f.string(from: r.startedAt)
            if groups.last?.0 == key { groups[groups.count - 1].1.append(r) } else { groups.append((key, [r])) }
        }
        return groups
    }

    var body: some View {
        List {
            if recorder.isRecording {
                Section {
                    NavigationLink { RideView() } label: { RecordingBanner() }
                }
            }

            if !store.summaries.isEmpty {
                Section { totals.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            }

            ForEach(byMonth, id: \.0) { month, rides in
                Section(month) {
                    ForEach(rides) { r in
                        NavigationLink { RideDetailView(rideID: r.id) } label: { RideRow(ride: r, metric: metric) }
                            .swipeActions { Button(role: .destructive) { pendingDelete = r } label: { Label("Delete", systemImage: "trash") } }
                    }
                }
            }

            if store.summaries.isEmpty && !recorder.isRecording {
                Section {
                    VStack(spacing: 12) {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                            .font(.system(size: 40)).foregroundStyle(Theme.accent)
                        Text("No rides yet").font(.headline)
                        Text(recorder.autoRecord
                             ? "Rides record by themselves once the scooter is moving. You can also start one from the Ride screen."
                             : "Start recording from the Ride screen, or turn on automatic recording below.")
                            .font(.subheadline).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                        if vm.isDemo {
                            Button { recorder.addSampleRide() } label: { Label("Add a sample ride", systemImage: "sparkles") }
                                .buttonStyle(.borderedProminent).padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 20)
                }
            }

            Section {
                Toggle("Record rides automatically", isOn: $recorder.autoRecord)
            } footer: {
                Text("Starts recording when the scooter has been moving for a few seconds, and saves the ride after five minutes stopped. Rides you start yourself keep going until you stop them. To record with Cruisr closed, allow location access \"Always\" when iOS asks.")
            }
        }
        .navigationTitle("Rides")
        .toolbar {
            if vm.isDemo && !store.summaries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { recorder.addSampleRide() } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add a sample ride")
                }
            }
        }
        .confirmationDialog("Delete this ride?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible, presenting: pendingDelete) { r in
            Button("Delete \(r.title)", role: .destructive) { store.delete(r.id) }
        } message: { _ in Text("This can't be undone.") }
    }

    private var totals: some View {
        let cal = Calendar.current
        let thisMonth = store.summaries.filter { cal.isDate($0.startedAt, equalTo: Date(), toGranularity: .month) }
        let allKm = store.summaries.map(\.distanceKm).reduce(0, +)
        let monthKm = thisMonth.map(\.distanceKm).reduce(0, +)
        let monthTime = thisMonth.map(\.movingS).reduce(0, +)
        let unit = Units.distanceUnit(metric)
        return HStack(spacing: 10) {
            StatTile(label: "This month", value: String(format: "%.1f", Units.distanceValue(monthKm, metric: metric)), unit: unit)
            StatTile(label: "Ride time", value: RideFormat.duration(monthTime), unit: "")
            StatTile(label: "All time", value: String(format: "%.0f", Units.distanceValue(allKm, metric: metric)), unit: unit)
        }
    }
}

private struct RideRow: View {
    let ride: RideSummary
    let metric: Bool

    var body: some View {
        HStack(spacing: 12) {
            RouteOutline(points: ride.outline, colors: ride.outlineColors)
                .frame(width: 62, height: 62)
                .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(ride.title).font(.headline).foregroundStyle(Theme.text).lineLimit(1)
                Text(ride.startedAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.caption).foregroundStyle(Theme.muted)
                HStack(spacing: 10) {
                    Label(Units.distance(ride.distanceKm, metric: metric, decimals: 1) ?? "—", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    Label(RideFormat.duration(ride.movingS), systemImage: "clock")
                    Label(Units.speed(ride.avgKmh, metric: metric, decimals: 0) ?? "—", systemImage: "speedometer")
                }
                .labelStyle(CompactLabel())
                .font(.caption.monospacedDigit()).foregroundStyle(Theme.text)
                if let place = ride.place {
                    Text(place).font(.caption2).foregroundStyle(Theme.dim).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) { configuration.icon.foregroundStyle(Theme.dim).imageScale(.small); configuration.title }
    }
}

/// "Recording · 1.2 mi · 4:31", ticking while a ride records.
struct RecordingBanner: View {
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var vm: ScooterViewModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            HStack(spacing: 10) {
                Circle().fill(recorder.state == .paused ? Theme.orange : Theme.danger).frame(width: 10, height: 10)
                Text(recorder.state == .paused ? "Paused" : "Recording").font(.subheadline.weight(.semibold))
                Text("·").foregroundStyle(Theme.dim)
                Text(Units.distance(recorder.distanceKm, metric: vm.useMetric, decimals: 2) ?? "—")
                Text("·").foregroundStyle(Theme.dim)
                Text(RideFormat.duration(recorder.elapsedS))
            }
            .font(.subheadline.monospacedDigit())
            .foregroundStyle(Theme.text)
        }
    }
}
