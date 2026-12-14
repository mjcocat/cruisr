import SwiftUI
import Charts
import NaveeCore

/// One recorded ride: a speed-coloured map, the headline numbers, charts of speed, elevation, battery and
/// power along the ride, time in speed zones, splits, and GPX export.
struct RideDetailView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var store: RideStore
    @Environment(\.dismiss) private var dismiss
    let rideID: String

    @State private var analysis: RideAnalysis?
    @State private var satellite = false
    @State private var fullMap = false
    @State private var renaming = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var gpxURL: URL?
    @State private var chart: ChartKind = .speed

    private var metric: Bool { vm.useMetric }

    enum ChartKind: String, CaseIterable, Identifiable {
        case speed = "Speed", elevation = "Elevation", battery = "Battery", power = "Power"
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if let a = analysis { content(a) } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .background(Theme.bg)
        .navigationTitle(analysis.map { title($0) } ?? "Ride")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Frozen(key: "\(gpxURL?.absoluteString ?? "")") {
                Menu {
                    if let url = gpxURL {
                        ShareLink(item: url) { Label("Export GPX", systemImage: "square.and.arrow.up") }
                    }
                    Button { newName = analysis?.track.name ?? ""; renaming = true } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete ride", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
                }
                .equatable()
            }
        }
        .task(id: rideID) { load() }
        .onChange(of: store.summaries) { _, _ in load() }   // place names arrive after saving
        .alert("Rename ride", isPresented: $renaming) {
            TextField("Ride name", text: $newName)
            Button("Save") { store.rename(rideID, to: newName); load() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this ride?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete ride", role: .destructive) { store.delete(rideID); dismiss() }
        } message: { Text("This can't be undone.") }
        .fullScreenCover(isPresented: $fullMap) {
            if let a = analysis { FullRideMap(analysis: a, metric: metric, satellite: $satellite) }
        }
    }

    private func load() {
        guard let t = store.load(rideID) else { return }
        analysis = RideAnalysis(t)
        gpxURL = store.gpxFile(rideID)
    }

    private func title(_ a: RideAnalysis) -> String {
        a.track.title(hourOfDay: Calendar.current.component(.hour, from: Date(timeIntervalSince1970: a.track.startedAt)))
    }

    // MARK: Layout

    private func content(_ a: RideAnalysis) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                mapCard(a)
                header(a)
                heroStats(a)
                chartsCard(a)
                zonesCard(a)
                splitsCard(a)
                moreCard(a)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 30)
        }
    }

    private func mapCard(_ a: RideAnalysis) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .topTrailing) {
                RideMapView(analysis: a, satellite: satellite, interactive: false, metric: metric)
                    .frame(height: 300)
                    .onTapGesture { fullMap = true }
                HStack(spacing: 8) {
                    mapButton(satellite ? "map" : "globe.americas.fill") { satellite.toggle() }
                    mapButton("arrow.up.left.and.arrow.down.right") { fullMap = true }
                }
                .padding(10)
            }
            SpeedLegend(analysis: a, metric: metric)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Theme.surface)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.outline.opacity(0.6), lineWidth: 0.5))
        .padding(.top, 8)
    }

    private func mapButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
                .frame(width: 38, height: 38).background(.ultraThinMaterial, in: Circle())
        }
    }

    private func header(_ a: RideAnalysis) -> some View {
        let start = Date(timeIntervalSince1970: a.track.startedAt)
        let end = Date(timeIntervalSince1970: a.track.endedAt ?? a.track.samples.last?.t ?? a.track.startedAt)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title(a)).font(.title2.weight(.bold)).foregroundStyle(Theme.text)
            Text("\(start.formatted(date: .abbreviated, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                .font(.subheadline).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                Image(systemName: "scooter")
                Text(a.track.scooterName)
                if let place = RideSummary.placeText(a.track) { Text("·"); Text(place).lineLimit(1) }
            }
            .font(.footnote).foregroundStyle(Theme.dim)
        }
    }

    private func heroStats(_ a: RideAnalysis) -> some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            StatTile(label: "Distance", value: num(Units.distanceValue(a.distanceKm, metric: metric), 2), unit: Units.distanceUnit(metric), big: true)
            StatTile(label: "Moving time", value: RideFormat.duration(a.movingS), unit: "", big: true)
            StatTile(label: "Avg speed", value: num(Units.speedValue(a.avgMovingKmh, metric: metric), 1), unit: Units.speedUnit(metric), big: true)
            StatTile(label: "Top speed", value: num(Units.speedValue(a.maxKmh, metric: metric), 1), unit: Units.speedUnit(metric),
                     tint: RideColors.color(1))
            StatTile(label: "Energy", value: a.energyWh.map { num($0 - (a.regenWh ?? 0), 0) } ?? "—", unit: a.energyWh == nil ? "" : "Wh")
            StatTile(label: "Efficiency", value: efficiency(a).0, unit: efficiency(a).1)
            StatTile(label: "Battery used", value: a.batteryUsedPct.map { "\($0)" } ?? "—", unit: a.batteryUsedPct == nil ? "" : "%")
            StatTile(label: "Climb", value: a.elevationGainM.map { elev($0) } ?? "—", unit: a.elevationGainM == nil ? "" : elevUnit)
            StatTile(label: "Stops", value: "\(a.stops.count)", unit: "")
        }
    }

    private func chartsCard(_ a: RideAnalysis) -> some View {
        let series = a.series()
        let kinds = ChartKind.allCases.filter { k in
            switch k {
            case .speed: return true
            case .elevation: return series.contains { $0.altM != nil }
            case .battery: return series.contains { $0.batteryPct != nil }
            case .power: return series.contains { $0.powerW != nil }
            }
        }
        return Card(title: "Along the ride") {
            if kinds.count > 1 {
                Picker("Chart", selection: $chart) {
                    ForEach(kinds) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            RideChart(kind: kinds.contains(chart) ? chart : .speed, series: series, analysis: a, metric: metric)
                .frame(height: 190)
            Text(chartCaption(kinds.contains(chart) ? chart : .speed, a))
                .font(.caption).foregroundStyle(Theme.dim)
        }
    }

    private func chartCaption(_ k: ChartKind, _ a: RideAnalysis) -> String {
        switch k {
        case .speed:
            return "Average \(RideFormat.speed(a.avgMovingKmh, metric)) while moving, top \(RideFormat.speed(a.maxKmh, metric))."
        case .elevation:
            guard let lo = a.minAltM, let hi = a.maxAltM else { return "" }
            return "\(elev(a.elevationGainM ?? 0)) \(elevUnit) up, \(elev(a.elevationLossM ?? 0)) \(elevUnit) down · \(elev(lo))–\(elev(hi)) \(elevUnit) above sea level."
        case .battery:
            guard let s = a.batteryStart, let e = a.batteryEnd else { return "" }
            return "From \(s)% to \(e)%."
        case .power:
            var parts: [String] = []
            if let avg = a.avgPowerW { parts.append("Average \(num(avg, 0)) W while moving") }
            if let p = a.peakPowerW { parts.append("peak \(num(p, 0)) W") }
            if let r = a.regenWh, r > 0.5 { parts.append("\(num(r, 1)) Wh recovered braking") }
            return parts.joined(separator: ", ") + "."
        }
    }

    private func zonesCard(_ a: RideAnalysis) -> some View {
        let edgesShown: [Double] = metric ? [10, 20, 30, 40] : [5, 10, 15, 20, 25]
        let edgesKmh = edgesShown.map { metric ? $0 : $0 / Units.milesPerKm }
        let times = a.timeInSpeedBands(edgesKmh: edgesKmh)
        let total = max(1, times.reduce(0, +))
        let unit = Units.speedUnit(metric)
        func label(_ i: Int) -> String {
            if i == 0 { return "Under \(Int(edgesShown[0])) \(unit)" }
            if i == edgesShown.count { return "\(Int(edgesShown[i - 1]))+ \(unit)" }
            return "\(Int(edgesShown[i - 1]))–\(Int(edgesShown[i])) \(unit)"
        }
        func mid(_ i: Int) -> Double {
            let lo = i == 0 ? 0 : edgesKmh[i - 1]
            let hi = i == edgesKmh.count ? edgesKmh[i - 1] * 1.25 : edgesKmh[i]
            return (lo + hi) / 2
        }
        return Card(title: "Time in speed zones") {
            VStack(spacing: 8) {
                ForEach(times.indices.reversed(), id: \.self) { i in
                    HStack(spacing: 10) {
                        Text(label(i)).font(.footnote).foregroundStyle(Theme.muted).frame(width: 96, alignment: .leading)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Theme.raised)
                                Capsule().fill(RideColors.color(a.colorFraction(mid(i))))
                                    .frame(width: max(times[i] > 0 ? 6 : 0, g.size.width * times[i] / total))
                            }
                        }
                        .frame(height: 10)
                        Text(times[i] >= 1 ? RideFormat.duration(times[i]) : "—")
                            .font(.footnote.monospacedDigit()).foregroundStyle(Theme.text).frame(width: 54, alignment: .trailing)
                    }
                }
            }
        }
    }

    private func splitsCard(_ a: RideAnalysis) -> some View {
        let splits = a.splits(everyKm: metric ? 1 : 1 / Units.milesPerKm)
        let fastest = splits.filter { $0.distanceKm > (metric ? 0.9 : 1.45) }.map(\.avgKmh).max()
        return Group {
            if !splits.isEmpty {
                Card(title: metric ? "Kilometre splits" : "Mile splits") {
                    VStack(spacing: 0) {
                        HStack {
                            Text(metric ? "KM" : "MI").frame(width: 34, alignment: .leading)
                            Text("TIME").frame(maxWidth: .infinity, alignment: .leading)
                            Text("AVG").frame(width: 70, alignment: .trailing)
                            Text("ELEV").frame(width: 56, alignment: .trailing)
                            Text("WH").frame(width: 44, alignment: .trailing)
                        }
                        .font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.dim)
                        .padding(.bottom, 6)
                        ForEach(splits, id: \.index) { s in
                            let partial = s.distanceKm < (metric ? 0.9 : 1.45)
                            HStack {
                                Text(partial ? num(Units.distanceValue(s.distanceKm, metric: metric), 2) : "\(s.index)")
                                    .frame(width: 34, alignment: .leading)
                                Text(RideFormat.duration(s.durationS)).frame(maxWidth: .infinity, alignment: .leading)
                                HStack(spacing: 4) {
                                    if s.avgKmh == fastest, !partial { Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(RideColors.color(1)) }
                                    Text(num(Units.speedValue(s.avgKmh, metric: metric), 1))
                                }
                                .frame(width: 70, alignment: .trailing)
                                Text(s.elevationDeltaM.map { (($0 >= 0.5) ? "+" : "") + elev($0) } ?? "—").frame(width: 56, alignment: .trailing)
                                Text(s.energyWh.map { num($0, 0) } ?? "—").frame(width: 44, alignment: .trailing)
                            }
                            .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.text)
                            .padding(.vertical, 7)
                            .overlay(alignment: .top) { Divider().overlay(Theme.outline) }
                        }
                    }
                }
            }
        }
    }

    private func moreCard(_ a: RideAnalysis) -> some View {
        Card(title: "Details") {
            VStack(spacing: 0) {
                row("Elapsed time", RideFormat.duration(a.elapsedS))
                if a.track.pausedSeconds >= 1 { row("Paused", RideFormat.duration(a.track.pausedSeconds)) }
                row("Stopped", RideFormat.duration(max(0, a.elapsedS - a.movingS)))
                if let s = a.batteryStart, let e = a.batteryEnd { row("Battery", "\(s)% → \(e)%") }
                if let p = a.avgPowerW { row("Average power", "\(num(p, 0)) W") }
                if let p = a.peakPowerW { row("Peak power", "\(num(p, 0)) W") }
                if let r = a.regenWh, r > 0.1 { row("Recovered braking", "\(num(r, 1)) Wh") }
                if let t = a.maxTempC { row("Max battery temp", metric ? "\(num(t, 0)) °C" : "\(num(t * 9 / 5 + 32, 0)) °F") }
                if let o0 = a.track.odometerStartKm, let o1 = a.track.odometerEndKm, o1 > o0 {
                    row("Scooter odometer", "+\(num(Units.distanceValue(o1 - o0, metric: metric), 2)) \(Units.distanceUnit(metric))")
                }
                row("Points recorded", "\(a.track.samples.count)")
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(Theme.muted)
            Spacer()
            Text(value).foregroundStyle(Theme.text).monospacedDigit()
        }
        .font(.subheadline)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Divider().overlay(Theme.outline.opacity(0.6)) }
    }

    // MARK: Formatting

    private var elevUnit: String { metric ? "m" : "ft" }
    private func elev(_ m: Double) -> String { num(metric ? m : m * 3.28084, 0) }
    private func num(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v) }
    private func efficiency(_ a: RideAnalysis) -> (String, String) {
        guard let e = a.whPerKm else { return ("—", "") }
        return metric ? (num(e, 1), "Wh/km") : (num(e / Units.milesPerKm, 1), "Wh/mi")
    }
}

enum RideFormat {
    static func duration(_ s: Double) -> String {
        let t = Int(s.rounded())
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
    static func speed(_ kmh: Double, _ metric: Bool) -> String {
        String(format: "%.1f %@", Units.speedValue(kmh, metric: metric), Units.speedUnit(metric))
    }
}

// MARK: - Pieces

struct Card<Content: View>: View {
    let title: String
    let content: Content
    init(title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).foregroundStyle(Theme.text)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct StatTile: View {
    let label: String
    let value: String
    let unit: String
    var big = false
    var tint: Color = Theme.text

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.dim)
                .lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(.system(big ? .title2 : .title3, design: .rounded).weight(.semibold))
                    .foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(Theme.muted).lineLimit(1) }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// The colour scale under the map, labelled with the speeds it runs between.
struct SpeedLegend: View {
    let analysis: RideAnalysis
    let metric: Bool
    var body: some View {
        HStack(spacing: 10) {
            Text(String(format: "%.0f", Units.speedValue(analysis.scaleLowKmh, metric: metric)))
            Capsule().fill(LinearGradient(gradient: RideColors.gradient, startPoint: .leading, endPoint: .trailing))
                .frame(height: 8)
            Text(String(format: "%.0f+ %@", Units.speedValue(analysis.scaleHighKmh, metric: metric), Units.speedUnit(metric)))
        }
        .font(.caption.monospacedDigit()).foregroundStyle(Theme.muted)
    }
}

/// Speed / elevation / battery / power against distance.
struct RideChart: View {
    let kind: RideDetailView.ChartKind
    let series: [RideSeriesPoint]
    let analysis: RideAnalysis
    let metric: Bool

    private func x(_ p: RideSeriesPoint) -> Double { Units.distanceValue(p.distanceKm, metric: metric) }

    var body: some View {
        Chart {
            switch kind {
            case .speed:
                ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("Distance", x(p)), y: .value("Speed", Units.speedValue(p.speedKmh, metric: metric)))
                        .foregroundStyle(LinearGradient(gradient: RideColors.gradient, startPoint: .bottom, endPoint: .top))
                        .opacity(0.3)
                        .interpolationMethod(.monotone)
                    LineMark(x: .value("Distance", x(p)), y: .value("Speed", Units.speedValue(p.speedKmh, metric: metric)))
                        .foregroundStyle(LinearGradient(gradient: RideColors.gradient, startPoint: .bottom, endPoint: .top))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2))
                }
                RuleMark(y: .value("Average", Units.speedValue(analysis.avgMovingKmh, metric: metric)))
                    .foregroundStyle(Theme.muted.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .annotation(position: .top, alignment: .leading) {
                        Text("avg").font(.caption2).foregroundStyle(Theme.muted)
                    }
            case .elevation:
                ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                    if let a = p.altM {
                        AreaMark(x: .value("Distance", x(p)), yStart: .value("Base", base), yEnd: .value("Elevation", metric ? a : a * 3.28084))
                            .foregroundStyle(LinearGradient(colors: [Theme.blue.opacity(0.5), Theme.blue.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                            .interpolationMethod(.monotone)
                        LineMark(x: .value("Distance", x(p)), y: .value("Elevation", metric ? a : a * 3.28084))
                            .foregroundStyle(Theme.blue).interpolationMethod(.monotone)
                    }
                }
            case .battery:
                ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                    if let b = p.batteryPct {
                        LineMark(x: .value("Distance", x(p)), y: .value("Battery", b))
                            .foregroundStyle(Theme.ok).interpolationMethod(.stepEnd)
                    }
                }
            case .power:
                ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                    if let w = p.powerW {
                        BarMark(x: .value("Distance", x(p)), y: .value("Power", w), width: .fixed(2))
                            .foregroundStyle(w >= 0 ? Theme.orange : Theme.ok)
                    }
                }
            }
        }
        .chartXAxisLabel(Units.distanceUnit(metric), alignment: .trailing)
        .chartYAxisLabel(yLabel)
        .chartYScale(domain: yDomain)
        .chartXAxis { AxisMarks { _ in AxisGridLine().foregroundStyle(Theme.outline.opacity(0.5)); AxisValueLabel().foregroundStyle(Theme.dim) } }
        .chartYAxis { AxisMarks(position: .leading) { _ in AxisGridLine().foregroundStyle(Theme.outline.opacity(0.5)); AxisValueLabel().foregroundStyle(Theme.dim) } }
    }

    private var yLabel: String {
        switch kind {
        case .speed: return Units.speedUnit(metric)
        case .elevation: return metric ? "m" : "ft"
        case .battery: return "%"
        case .power: return "W"
        }
    }

    private var altitudes: [Double] { series.compactMap(\.altM).map { metric ? $0 : $0 * 3.28084 } }
    private var base: Double { (altitudes.min() ?? 0) - 5 }

    private var yDomain: ClosedRange<Double> {
        switch kind {
        case .speed:
            let hi = series.map { Units.speedValue($0.speedKmh, metric: metric) }.max() ?? 10
            return 0...max(10, hi * 1.1)
        case .elevation:
            let lo = altitudes.min() ?? 0, hi = altitudes.max() ?? 10
            return (lo - 5)...max(lo + 20, hi + 5)
        case .battery:
            let vals = series.compactMap(\.batteryPct)
            return Double(max(0, (vals.min() ?? 0) - 5))...Double(min(100, (vals.max() ?? 100) + 5))
        case .power:
            let vals = series.compactMap(\.powerW)
            return min(0, vals.min() ?? 0)...max(100, (vals.max() ?? 100) * 1.1)
        }
    }
}

/// The ride map full screen, pannable and zoomable.
struct FullRideMap: View {
    let analysis: RideAnalysis
    let metric: Bool
    @Binding var satellite: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var fit = 0

    var body: some View {
        ZStack(alignment: .top) {
            RideMapView(analysis: analysis, satellite: satellite, interactive: true, metric: metric, fitTick: fit).ignoresSafeArea()
            HStack {
                circle("xmark") { dismiss() }
                Spacer()
                circle(satellite ? "map" : "globe.americas.fill") { satellite.toggle() }
                circle("scope") { fit += 1 }
            }
            .padding(.horizontal, 14).padding(.top, 6)
            VStack {
                Spacer()
                SpeedLegend(analysis: analysis, metric: metric)
                    .padding(12).background(.ultraThinMaterial, in: Capsule())
                    .padding(.horizontal, 24).padding(.bottom, 20)
            }
        }
    }

    private func circle(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.headline.weight(.bold)).foregroundStyle(Theme.text)
                .frame(width: 44, height: 44).background(.ultraThinMaterial, in: Circle())
        }
    }
}
