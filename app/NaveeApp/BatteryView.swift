import SwiftUI
import Charts
import NaveeCore

/// Battery & charging: the charge in progress with time to full, the battery's health and measured capacity
/// over time, and every charge logged on the connected (or last connected) scooter.
struct BatteryView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var charges: ChargeRecorder
    /// Section notes tucked behind info buttons; these are the open ones.
    @State private var openNotes: Set<String> = []

    private var r: Readings { vm.readings }
    private var charging: Bool { ChargeDetector.isCharging(current: r.current, chargingState: r.chargingStateRaw) }
    private var analyses: [ChargeAnalysis] { charges.scooterSessions.map(ChargeAnalysis.init) }

    var body: some View {
        List {
            Section { nowCard.listRowInsets(EdgeInsets()).listRowBackground(Color.clear) }

            Section {
                healthRows
            } header: {
                InfoHeader("Battery health", id: "health", open: $openNotes, about: "About battery health")
            } footer: {
                if openNotes.contains("health") { Text("Measured capacity is the energy that went into the pack divided by how much it filled, from charges of 15 % or more. It's the most honest health check: it drops as the pack ages.") }
            }

            if charges.canKeepOn {
                Section {
                    Toggle("Keep the scooter on while charging", isOn: $charges.keepOnWhileCharging)
                } header: {
                    InfoHeader(nil, id: "keepOn", open: $openNotes, about: "About keeping the scooter on")
                } footer: {
                    if openNotes.contains("keepOn") { Text("A locked scooter switches itself off after its \"stay on while locked\" time, which ends Cruisr's connection and the charge log with it. With this on, Cruisr raises that time to 24 hours for the charge, then puts your setting back.") }
                }
            }

            Section {
                // Frozen: this screen redraws as readings come in, which made an open menu flash.
                Frozen(key: "\(String(describing: charges.chargeAlertLevel))|\(fullLabel)") {
                    Picker("Charge alert", selection: $charges.chargeAlertLevel) {
                        Text("Off").tag(Int?.none)
                        Text(fullLabel).tag(Int?.some(ChargeRecorder.whenFull))
                        ForEach(BatteryAlertTracker.chargeChoices.filter { $0 < 100 }, id: \.self) { l in
                            Text("At \(l)%").tag(Int?.some(l))
                        }
                    }
                }
                .equatable()
                Frozen(key: "\(String(describing: charges.lowAlertLevel))") {
                    Picker("Low battery alert", selection: $charges.lowAlertLevel) {
                        Text("Off").tag(Int?.none)
                        ForEach(BatteryAlertTracker.lowChoices, id: \.self) { l in Text("\(l)%").tag(Int?.some(l)) }
                    }
                }
                .equatable()
            } header: {
                InfoHeader("Alerts", id: "alerts", open: $openNotes, about: "About alerts")
            } footer: {
                if openNotes.contains("alerts") { Text("A notification when a charge is done (or reaches your level, handy on scooters without a charge limit), and when the battery runs low. They work while Cruisr is connected, including in the background. A locked scooter can switch itself off partway through a charge; then Cruisr lets you know when it should be done, going by its estimate. Keeping the scooter on while charging (above) gives you the real alert.") }
            }

            if vm.canScheduleCharging { ScheduledChargingSection() }

            let points = capacityPoints
            if points.count >= 2 {
                Section("Measured capacity") {
                    Chart(points) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Wh", p.wh))
                            .foregroundStyle(Theme.ok).interpolationMethod(.monotone)
                        PointMark(x: .value("Date", p.date), y: .value("Wh", p.wh)).foregroundStyle(Theme.ok)
                    }
                    .chartYScale(domain: (points.map(\.wh).min()! * 0.9)...(points.map(\.wh).max()! * 1.05))
                    .chartYAxisLabel("Wh")
                    .frame(height: 150)
                    .padding(.vertical, 6)
                }
            }

            Section {
                if charges.scooterSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No charges logged yet").font(.subheadline.weight(.semibold))
                        Text("Leave Cruisr connected while the scooter charges (the scooter needs to stay on, so turn on Keep the scooter on while charging if you lock it) and each charge is logged here: how long it took, the energy it added, and how fast each part of the charge went. The time-to-full estimate learns from them.")
                            .font(.footnote).foregroundStyle(Theme.muted)
                        if vm.isDemo {
                            Button { charges.addSampleCharges() } label: { Label("Add sample charges", systemImage: "sparkles") }
                                .padding(.top, 4)
                        }
                    }
                    .padding(.vertical, 4)
                } else {
                    ForEach(charges.scooterSessions) { s in
                        NavigationLink { ChargeDetailView(sessionID: s.id) } label: { ChargeRow(analysis: ChargeAnalysis(s)) }
                            .swipeActions { Button(role: .destructive) { charges.delete(s.id) } label: { Label("Delete", systemImage: "trash") } }
                    }
                }
            } header: {
                Text("Charge history")
            }
        }
        .navigationTitle("Battery & charging")
        .navigationBarTitleDisplayMode(.inline)
        .animation(.easeInOut(duration: 0.2), value: openNotes)
    }

    // MARK: Now

    @ViewBuilder private var nowCard: some View {
        if charging {
            let minutes = charges.minutesToFull(r)
            let target = (r.chargeLimitPercent ?? 0) > 0 ? r.chargeLimitPercent! : 100
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Label("Charging", systemImage: "bolt.fill").font(.headline).foregroundStyle(Theme.ok)
                    Spacer()
                    Text("\(r.batteryPercent.map(String.init) ?? "—")%").font(.system(.largeTitle, design: .rounded).weight(.semibold))
                }
                ProgressView(value: Double(r.batteryPercent ?? 0), total: 100).tint(Theme.ok)
                if let m = minutes {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(ChargeAnalysis.formatMinutes(m)).font(.title2.weight(.semibold))
                        Text("to \(target)%").foregroundStyle(Theme.muted)
                        Spacer()
                        Text("around \(Date().addingTimeInterval(m * 60).formatted(date: .omitted, time: .shortened))")
                            .foregroundStyle(Theme.muted)
                    }
                } else if (r.batteryPercent ?? 0) >= target {
                    Text("Charged to \(target)%").font(.title3.weight(.semibold))
                }
                HStack(spacing: 10) {
                    mini("Power", r.voltage.flatMap { v in r.current.map { a in String(format: "%.0f W", v * -a) } } ?? "—")
                    mini("Current", r.current.map { String(format: "%.1f A", -$0) } ?? "—")
                    mini("Temp", r.temperature.map { vm.useMetric ? String(format: "%.0f °C", $0) : String(format: "%.0f °F", $0 * 9 / 5 + 32) } ?? "—")
                }
                if let c = charges.current {
                    let a = ChargeAnalysis(c)
                    Text("Logging since \(Date(timeIntervalSince1970: c.startedAt).formatted(date: .omitted, time: .shortened)) · +\(a.pctAdded)%\(a.energyWh.map { String(format: " · %.0f Wh", $0) } ?? "")")
                        .font(.caption).foregroundStyle(Theme.dim)
                }
                Text(charges.model.learned.isEmpty
                     ? "Estimate from the charging current; it gets better after a few logged charges."
                     : "Estimate from the charging current and your last charges (the last 20 % is slower).")
                    .font(.caption2).foregroundStyle(Theme.dim)
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        } else {
            HStack(spacing: 14) {
                BatteryGauge(percent: r.batteryPercent, charging: false, subtitle: nil, size: 84)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Not charging").font(.headline)
                    if let last = charges.scooterSessions.first {
                        Text("Last charge \(Date(timeIntervalSince1970: last.startedAt).formatted(.relative(presentation: .named))), to \(last.endPct ?? 0)%")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    Text("Plug in with Cruisr connected to see time to full.").font(.footnote).foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func mini(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(Theme.dim)
            Text(value).font(.subheadline.monospacedDigit().weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Health

    @ViewBuilder private var healthRows: some View {
        if let h = r.batteryHealthPercent ?? charges.scooterSessions.first?.reportedHealthPct {
            LabeledContent("Reported health", value: "\(h)%")
        }
        if let c = r.chargeCycles ?? charges.scooterSessions.first?.cycles {
            LabeledContent("Charge cycles", value: "\(c)")
        }
        if let ah = r.ratedCapacityAh ?? charges.scooterSessions.first?.ratedAh {
            LabeledContent("Rated capacity", value: String(format: "%.2f Ah", ah))
        }
        if let latest = capacityPoints.last {
            LabeledContent("Measured capacity", value: String(format: "%.0f Wh", latest.wh))
        }
        if let first = capacityPoints.first, let last = capacityPoints.last, capacityPoints.count >= 3 {
            let change = (last.wh - first.wh) / first.wh * 100
            LabeledContent("Since \(first.date.formatted(date: .abbreviated, time: .omitted))",
                           value: String(format: "%+.1f%%", change))
        }
        if r.batteryHealthPercent == nil && charges.scooterSessions.isEmpty {
            Text("Connect to the scooter to read its battery.").foregroundStyle(Theme.muted)
        }
    }

    struct CapacityPoint: Identifiable { let date: Date; let wh: Double; var id: Date { date } }

    /// Measured capacity per charge, oldest first.
    private var fullLabel: String {
        if let l = vm.readings.chargeLimitPercent, l >= 50, l < 100 { return String(localized: "When full (\(l)% limit)") }
        return String(localized: "When full")
    }

    private var capacityPoints: [CapacityPoint] {
        analyses.compactMap { a in a.measuredPackWh.map { CapacityPoint(date: Date(timeIntervalSince1970: a.session.startedAt), wh: $0) } }
            .sorted { $0.date < $1.date }
    }
}

/// Scheduled charging (the UT5 MAX and the models the official app offers it on): plug in now, and the scooter holds
/// off charging until the start time. Cruisr sets the scooter's clock to the phone's whenever it sets a start, since
/// the scooter's clock can't be read back. Off the UT5 MAX the start is a whole hour, as in the official app.
private struct ScheduledChargingSection: View {
    @EnvironmentObject var vm: ScooterViewModel
    @State private var start = ScheduledChargingSection.defaultStart()
    @State private var openNotes: Set<String> = []

    private static func defaultStart() -> Date {
        // Next whole hour at least an hour away.
        let cal = Calendar.current
        let next = cal.nextDate(after: Date().addingTimeInterval(3600), matching: DateComponents(minute: 0),
                                matchingPolicy: .nextTime) ?? Date().addingTimeInterval(3600)
        return next
    }

    private var wholeHours: Bool { !Session.chargeStartAnyMinute(vm.advertisedID) }

    /// The start to send: as picked on the UT5 MAX, else rounded up to the hour (down if that passes 48 hours).
    private var sendable: Date {
        guard wholeHours else { return start }
        let cal = Calendar.current
        let floor = cal.date(from: cal.dateComponents([.year, .month, .day, .hour], from: start)) ?? start
        let up = floor < start ? floor.addingTimeInterval(3600) : floor
        return up.timeIntervalSinceNow > 48 * 3600 ? floor : up
    }

    var body: some View {
        Section {
            Toggle("Scheduled charging", isOn: Binding(
                get: { vm.scheduledChargingOn },
                set: { vm.apply(SettingsCatalog.setting("timed_charging")!, value: $0 ? 1 : 0) }))
            if let s = vm.chargeStart {
                LabeledContent("Starts", value: s.formatted(date: .abbreviated, time: .shortened))
            }
            DatePicker("New start", selection: $start,
                       in: Date().addingTimeInterval(60)...Date().addingTimeInterval(48 * 3600),
                       displayedComponents: [.date, .hourAndMinute])
            if wholeHours {
                LabeledContent("Starts on the hour", value: sendable.formatted(date: .abbreviated, time: .shortened))
            }
            Button("Set start time") { vm.setChargeStart(sendable) }
            if ["charge_start", "timed_charging"].contains(vm.lastChangeKey ?? ""), let m = vm.changeMessage {
                Text(m).font(.caption).foregroundStyle(Theme.muted)
            }
        } header: {
            InfoHeader("Scheduled charging", id: "schedule", open: $openNotes, about: "About scheduled charging")
        } footer: {
            if openNotes.contains("schedule") { Text("Plug in whenever you like and the scooter waits until the start time, for example to charge on off-peak power or finish just before you leave. Set a time within the next 48 hours, then turn Scheduled charging on. Cruisr sets the scooter's clock each time. Still being confirmed on real charges: if a charge doesn't start, a smart plug is the safe fallback.") }
        }
    }
}

private struct ChargeRow: View {
    let analysis: ChargeAnalysis
    var body: some View {
        let s = analysis.session
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Theme.ok.opacity(0.15))
                Image(systemName: "bolt.fill").foregroundStyle(Theme.ok)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text("\(s.startPct ?? 0)% → \(s.endPct ?? 0)%").font(.headline)
                Text(Date(timeIntervalSince1970: s.startedAt).formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.caption).foregroundStyle(Theme.muted)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 3) {
                Text(ChargeAnalysis.formatMinutes(analysis.durationS / 60)).font(.subheadline.monospacedDigit())
                if let e = analysis.energyWh { Text(String(format: "%.0f Wh", e)).font(.caption.monospacedDigit()).foregroundStyle(Theme.muted) }
            }
        }
        .padding(.vertical, 2)
    }
}

/// One logged charge: how it went, with charge and power over time.
struct ChargeDetailView: View {
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var vm: ScooterViewModel
    @Environment(\.dismiss) private var dismiss
    let sessionID: String
    @State private var confirmDelete = false

    var body: some View {
        if let s = charges.sessions.first(where: { $0.id == sessionID }) {
            let a = ChargeAnalysis(s)
            let series = a.series()
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(s.startPct ?? 0)% → \(s.endPct ?? 0)%").font(.title.weight(.bold))
                        Text("\(Date(timeIntervalSince1970: s.startedAt).formatted(date: .abbreviated, time: .shortened)) · \(s.scooterName)")
                            .font(.subheadline).foregroundStyle(Theme.muted)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    LabeledContent("Duration", value: ChargeAnalysis.formatMinutes(a.durationS / 60))
                    LabeledContent("Added", value: "\(a.pctAdded)%")
                    if let e = a.energyWh { LabeledContent("Energy into the pack", value: String(format: "%.0f Wh", e)) }
                    if let p = a.avgPowerW { LabeledContent("Average power", value: String(format: "%.0f W", p)) }
                    if let p = a.peakPowerW { LabeledContent("Peak power", value: String(format: "%.0f W", p)) }
                    if let t = a.maxTempC {
                        LabeledContent("Max battery temp", value: vm.useMetric ? String(format: "%.0f °C", t) : String(format: "%.0f °F", t * 9 / 5 + 32))
                    }
                    if let w = a.measuredPackWh { LabeledContent("Implied capacity", value: String(format: "%.0f Wh", w)) }
                }
                if !a.ratePctPerHour.isEmpty {
                    Section {
                        ForEach(ChargeRateModel.Band.allCases.filter { a.ratePctPerHour[$0] != nil }, id: \.self) { b in
                            LabeledContent(bandLabel(b), value: String(format: "%.0f %%/h", a.ratePctPerHour[b]!))
                        }
                    } header: { Text("Charging speed") } footer: { Text("Charging slows near full as the charger tapers off; the estimate uses these to predict your next charge.") }
                }
                Section("Charge") {
                    Chart {
                        ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                            if let pct = p.pct {
                                AreaMark(x: .value("Time", p.elapsedS / 60), y: .value("%", pct))
                                    .foregroundStyle(LinearGradient(colors: [Theme.ok.opacity(0.4), Theme.ok.opacity(0.05)], startPoint: .top, endPoint: .bottom))
                                LineMark(x: .value("Time", p.elapsedS / 60), y: .value("%", pct)).foregroundStyle(Theme.ok)
                            }
                        }
                    }
                    .chartYScale(domain: 0...100)
                    .chartXAxisLabel("minutes", alignment: .trailing)
                    .frame(height: 170).padding(.vertical, 6)
                }
                if series.contains(where: { $0.powerW != nil }) {
                    Section("Power") {
                        Chart {
                            ForEach(Array(series.enumerated()), id: \.offset) { _, p in
                                if let w = p.powerW {
                                    LineMark(x: .value("Time", p.elapsedS / 60), y: .value("W", w)).foregroundStyle(Theme.orange)
                                }
                            }
                        }
                        .chartXAxisLabel("minutes", alignment: .trailing)
                        .chartYAxisLabel("W")
                        .frame(height: 150).padding(.vertical, 6)
                    }
                }
            }
            .navigationTitle("Charge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                }
            }
            .confirmationDialog("Delete this charge?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) { charges.delete(sessionID); dismiss() }
            }
        } else {
            Text("This charge was deleted.").foregroundStyle(Theme.muted)
        }
    }

    private func bandLabel(_ b: ChargeRateModel.Band) -> String {
        switch b { case .bulk: return "Up to 80%"; case .taper: return "80–90%"; case .top: return "90–100%" }
    }
}
