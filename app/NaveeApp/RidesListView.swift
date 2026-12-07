import SwiftUI
import NaveeCore

/// A scooter whose rides to show: its normalized serial, and its name for rides recorded before serials were stored.
struct RideScooter: Equatable {
    let serial: String
    let name: String
}

extension RideSummary {
    func isFrom(_ s: RideScooter) -> Bool {
        if let serial = scooterSerial.map(Session.normalizedSerial), !serial.isEmpty { return serial == s.serial }
        return scooterName == s.name
    }
}

extension ScooterViewModel {
    /// The connected scooter, for showing only its rides; nil in demo mode or before its serial has been read.
    var rideScooter: RideScooter? {
        guard !isDemo, let raw = readings.serial, case let serial = Session.normalizedSerial(raw), !serial.isEmpty else { return nil }
        return RideScooter(serial: serial, name: displayName)
    }
}

/// Ride history: totals, then every ride by month with its route outline coloured by speed.
struct RidesListView: View {
    /// Opened from a scooter's own screen: only that scooter's rides, with no scooter picker. nil (the front page):
    /// every scooter's rides, with the picker.
    var scooter: RideScooter? = nil
    /// Section notes tucked behind info buttons; these are the open ones.
    @State private var openNotes: Set<String> = []
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var store: RideStore
    @State private var pendingDelete: RideSummary?
    /// The scooter to show rides for (nil = all).
    @State private var scooterFilter: String?

    private var metric: Bool { vm.useMetric }

    /// A ride's scooter: its serial, or its name for rides recorded before serials were stored.
    private func scooterKey(_ r: RideSummary) -> String { r.scooterSerial.map(Session.normalizedSerial) ?? r.scooterName }

    /// The scooters that have rides, newest name first.
    private struct ScooterOption: Hashable { let key: String; let name: String }

    private var scooters: [ScooterOption] {
        var out: [ScooterOption] = []
        for r in store.summaries where !out.contains(where: { $0.key == scooterKey(r) }) {
            out.append(ScooterOption(key: scooterKey(r), name: displayName(for: r)))
        }
        return out
    }

    private func displayName(for r: RideSummary) -> String {
        if let serial = r.scooterSerial.map(Session.normalizedSerial), let saved = vm.savedScooters.first(where: { $0.serial == serial }) { return saved.name }
        return r.scooterName
    }

    /// Every ride this screen covers: one scooter's when opened from its screen, else all of them.
    private var pool: [RideSummary] {
        guard let s = scooter else { return store.summaries }
        return store.summaries.filter { $0.isFrom(s) }
    }

    private var rides: [RideSummary] {
        guard scooter == nil, let f = scooterFilter else { return pool }
        return pool.filter { scooterKey($0) == f }
    }

    private var byMonth: [(String, [RideSummary])] {
        let f = DateFormatter(); f.dateFormat = "LLLL yyyy"
        var groups: [(String, [RideSummary])] = []
        for r in rides {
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

            if scooter == nil && scooters.count > 1 {
                Section {
                    Picker("Scooter", selection: $scooterFilter) {
                        Text("All").tag(String?.none)
                        ForEach(scooters, id: \.key) { Text($0.name).tag(Optional($0.key)) }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                }
            }

            if !rides.isEmpty {
                Section { totals.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }
            }

            ForEach(byMonth, id: \.0) { month, rides in
                Section(month) {
                    ForEach(rides) { r in
                        NavigationLink { RideDetailView(rideID: r.id) } label: {
                            RideRow(ride: r, metric: metric, scooter: scooter == nil && scooters.count > 1 && scooterFilter == nil ? displayName(for: r) : nil)
                        }
                            .swipeActions { Button(role: .destructive) { pendingDelete = r } label: { Label("Delete", systemImage: "trash") } }
                    }
                }
            }

            if pool.isEmpty && !recorder.isRecording {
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
            } header: {
                InfoHeader(nil, id: "auto", open: $openNotes, about: "About automatic recording")
            } footer: {
                if openNotes.contains("auto") { Text("Starts recording when the scooter has been moving for a few seconds, and saves the ride after five minutes stopped. Rides you start yourself keep going until you stop them. To record with Cruisr closed, allow location access \"Always\" when iOS asks.") }
            }
        }
        .navigationTitle("Rides")
        .animation(.easeInOut(duration: 0.2), value: openNotes)
        .toolbar {
            if vm.isDemo && !pool.isEmpty {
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
        let thisMonth = rides.filter { cal.isDate($0.startedAt, equalTo: Date(), toGranularity: .month) }
        let allKm = rides.map(\.distanceKm).reduce(0, +)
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
    /// Shown when rides from several scooters are listed together.
    var scooter: String? = nil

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
                let footnote = [scooter, ride.place].compactMap { $0 }.joined(separator: " · ")
                if !footnote.isEmpty {
                    Text(footnote).font(.caption2).foregroundStyle(Theme.dim).lineLimit(1)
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
