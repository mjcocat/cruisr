import SwiftUI
import Charts
import NaveeCore

// Cruisr Intelligence: the screens on top of NaveeCore's Insights engine. Everything is worked out on the
// phone from rides, charges and maintenance reminders Cruisr already keeps.

extension IntelligenceReport {
    /// The report for the connected scooter (every ride in demo mode or before its serial is known).
    @MainActor
    static func current(vm: ScooterViewModel, rides: RideStore, charges: ChargeRecorder,
                        maintenance: MaintenanceStore) -> IntelligenceReport {
        let summaries = vm.rideScooter.map { s in rides.summaries.filter { $0.isFrom(s) } } ?? rides.summaries
        let serial = vm.readings.serial.map(Session.normalizedSerial)
        let modelID = vm.advertisedID != 0 ? vm.advertisedID : (summaries.first?.stats?.modelID ?? 0)
        let live = charges.current.flatMap { c in c.isFrom(serial: serial ?? "", name: vm.displayName) ? c : nil }
        return Intelligence.report(IntelligenceInput(
            rides: summaries.compactMap(\.stats),
            charges: charges.scooterSessions,
            liveCharge: live,
            reminders: serial.map { maintenance.reminders(for: $0) } ?? [],
            odometerKm: vm.readings.odometerKm,
            batteryPct: vm.readings.batteryPercent,
            modelID: modelID,
            ratedCapacityAh: vm.readings.ratedCapacityAh,
            units: InsightUnits(metric: vm.useMetric)))
    }
}

private extension Insight.Tone {
    var color: Color {
        switch self { case .good: return Theme.ok; case .info: return Theme.accent; case .warning: return Theme.orange }
    }
}

/// One insight: icon, headline, one line of detail.
struct InsightRow: View {
    let insight: Insight
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: insight.symbol)
                .font(.title3)
                .foregroundStyle(insight.tone.color)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(insight.title).font(.subheadline.weight(.semibold))
                Text(insight.detail).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Home's card: the most useful insight right now, opening Cruisr Intelligence.
struct HomeInsightCard: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore

    var body: some View {
        let report = IntelligenceReport.current(vm: vm, rides: rideStore, charges: charges, maintenance: maintenance)
        NavigationLink { IntelligenceView() } label: {
            if let top = report.insights.first {
                InsightRow(insight: top)
            } else {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Cruisr Intelligence").font(.subheadline.weight(.semibold))
                        Text("Ride and charge with Cruisr connected and it learns your range, battery health and records.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                    }
                } icon: { Image(systemName: "sparkles").foregroundStyle(Theme.accent) }
            }
        }
    }
}

struct IntelligenceView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore

    private var units: InsightUnits { InsightUnits(metric: vm.useMetric) }

    var body: some View {
        let report = IntelligenceReport.current(vm: vm, rides: rideStore, charges: charges, maintenance: maintenance)
        List {
            if !report.insights.isEmpty {
                Section("Insights") {
                    ForEach(report.insights) { InsightRow(insight: $0) }
                }
            }

            batterySection(report)
            rangeSection(report)
            speedSection(report)
            achievementsSection(report.achievements)

            if !report.learning.isEmpty {
                Section {
                    ForEach(report.learning, id: \.self) { line in
                        Label(line, systemImage: "hourglass").font(.footnote).foregroundStyle(Theme.muted)
                    }
                } header: { Text("Still learning") }
            }

            Section {
                EmptyView()
            } footer: {
                Text("Worked out on this iPhone from your rides, charges and reminders. Nothing is sent anywhere. These are estimates from your own data, not manufacturer figures.")
            }
        }
        .navigationTitle("Cruisr Intelligence")
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Battery

    @ViewBuilder private func batterySection(_ r: IntelligenceReport) -> some View {
        if let b = r.battery {
            Section {
                LabeledContent("Capacity now", value: "\(Int(b.currentWh.rounded())) Wh")
                LabeledContent("Of rated \(Int(b.ratedWh.rounded())) Wh", value: "\(Int(b.percentOfRated.rounded()))%")
                if let fade = b.fadePercent {
                    LabeledContent("Lost since \(b.firstDate.formatted(date: .abbreviated, time: .omitted))",
                                   value: fade < 1 ? String(localized: "none measurable") : "\(Int(fade.rounded()))%")
                }
                if let y = b.fadePerYearPercent {
                    LabeledContent("Ageing rate", value: String(localized: "about \(Int(y.rounded()))% a year"))
                }
                if let lost = r.rangeLostKm {
                    LabeledContent("Range lost to ageing", value: units.distance(lost))
                }
                if let h = b.reportedHealthPct { LabeledContent("Battery's own health figure", value: "\(h)%") }
                if let c = b.cycles { LabeledContent("Charge cycles", value: "\(c)") }
                if b.points.count >= 2 {
                    Chart(b.points, id: \.date) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Wh", p.wh))
                            .foregroundStyle(Theme.ok).interpolationMethod(.monotone)
                        PointMark(x: .value("Date", p.date), y: .value("Wh", p.wh)).foregroundStyle(Theme.ok)
                    }
                    .chartYScale(domain: (b.points.map(\.wh).min()! * 0.9)...(max(b.ratedWh, b.points.map(\.wh).max()!) * 1.05))
                    .chartYAxisLabel("Wh")
                    .frame(height: 140)
                    .padding(.vertical, 4)
                }
            } header: { Text("Battery health") } footer: {
                Text("Capacity is measured from charges that add 15% or more with Cruisr connected: energy in, divided by how much of the pack it filled. Single charges vary, so it uses the middle of the latest three.")
            }
        }
    }

    // MARK: Range

    @ViewBuilder private func rangeSection(_ r: IntelligenceReport) -> some View {
        if let p = r.range {
            Section {
                LabeledContent("You use", value: units.efficiency(p.whPerKm))
                LabeledContent("Full charge", value: String(localized: "about \(units.distance(p.fullRangeKm))"))
                if let pct = vm.readings.batteryPercent {
                    LabeledContent("At \(pct)% now", value: String(localized: "about \(units.distance(p.rangeKm(atPercent: Double(pct))))"))
                }
            } header: { Text("Your range") } footer: {
                Text("From your last \(p.ridesUsed) rides with power readings, so it reflects your weight, speed, routes and weather.")
            }
        }
    }

    // MARK: Speed

    @ViewBuilder private func speedSection(_ r: IntelligenceReport) -> some View {
        if let e = r.speedEfficiency {
            Section {
                Chart(e.bands, id: \.low) { b in
                    BarMark(x: .value("Speed", b.low), y: .value("Wh", units.efficiencyValue(b.whPerKm)))
                        .foregroundStyle(b.low >= e.bestLow && b.low < e.bestHigh ? Theme.ok : Theme.accent.opacity(0.45))
                }
                .chartXAxisLabel(alignment: .trailing) { Text(e.unit) }
                .chartYAxisLabel("Wh/\(units.distanceName)")
                .frame(height: 160)
                .padding(.vertical, 4)
                Text("Most efficient between \(e.bestLow) and \(e.bestHigh) \(e.unit): about \(units.efficiency(e.bestWhPerKm)).")
                    .font(.footnote)
            } header: { Text("Energy by speed") } footer: {
                Text("Every stretch you've ridden with power readings, grouped by speed. Starts, stops and hills count too, so very low speeds look expensive.")
            }
        }
    }

    // MARK: Achievements

    @ViewBuilder private func achievementsSection(_ a: Achievements) -> some View {
        if a.rideCount > 0 {
            Section {
                ForEach(a.records) { rec in
                    LabeledContent {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(rec.value).monospacedDigit()
                            if rec.kind != .bestMonth {
                                Text(rec.date.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.dim)
                            }
                        }
                    } label: {
                        Label(rec.title, systemImage: symbol(rec.kind))
                    }
                }
                LabeledContent {
                    Text(a.currentStreakDays > 0 ? String(localized: "\(a.currentStreakDays) days") : "—")
                } label: { Label("Riding streak", systemImage: "flame") }
                LabeledContent {
                    Text("\(a.longestStreakDays) days")
                } label: { Label("Longest streak", systemImage: "flame.fill") }
                LabeledContent {
                    Text("\(units.distance(a.totalKm)) · \(a.rideCount) rides")
                } label: { Label("All time", systemImage: "sum") }
            } header: { Text("Personal records") }
        }
    }

    private func symbol(_ k: Achievements.Record.Kind) -> String {
        switch k {
        case .longestRide: return "point.topleft.down.to.point.bottomright.curvepath"
        case .longestTime: return "clock"
        case .biggestClimb: return "mountain.2"
        case .mostEfficient: return "leaf"
        case .topSpeed: return "speedometer"
        case .bestMonth: return "calendar"
        }
    }
}
