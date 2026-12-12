import SwiftUI
import NaveeCore

/// Connected home: battery gauge, lock/unlock, headline readings, link to settings. In demo mode it also
/// shows Ride/Charge toggles so the simulation can be exercised.
struct HomeView: View {
    @EnvironmentObject var vm: ScooterViewModel
    @EnvironmentObject var recorder: RideRecorder
    @EnvironmentObject var rideStore: RideStore
    @EnvironmentObject var charges: ChargeRecorder
    @EnvironmentObject var maintenance: MaintenanceStore
    @State private var sharing: SavedScooter?
    @State private var renaming = false
    @State private var newName = ""
    /// This scooter's rides (all of them in demo mode, or before the serial has been read).
    private var rideCount: Int {
        guard let s = vm.rideScooter else { return rideStore.summaries.count }
        return rideStore.summaries.filter { $0.isFrom(s) }.count
    }

    private var locked: Bool { vm.readings.locked ?? false }
    private var charging: Bool { (vm.readings.chargingStateRaw ?? 0) != 0 || (vm.readings.current ?? 0) < -0.05 }
    private var rangeSubtitle: String? {
        if charging {
            if let m = charges.minutesToFull(vm.readings) {
                let limit = vm.readings.chargeLimitPercent ?? 0
                return "charging · \(ChargeAnalysis.formatMinutes(m)) to \(limit > 0 ? limit : 100)%"
            }
            return "charging"
        }
        if let d = Units.distance(vm.readings.remainingRangeKm, metric: vm.useMetric, decimals: 0) {
            return "about \(d)"
        }
        return nil
    }

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    BatteryGauge(percent: vm.readings.batteryPercent, charging: charging, subtitle: rangeSubtitle)
                    if let s = vm.readings.speedKmh, s > 0.1,
                       let text = Units.speed(s, metric: vm.useMetric, decimals: 0) {
                        Text(text)
                            .font(.system(.title2, design: .rounded)).fontWeight(.semibold)
                            .foregroundStyle(Theme.ok)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                VStack(spacing: 6) {
                    LockControl(locked: vm.readings.locked) { vm.setLocked(!locked) }
                    if let m = vm.changeMessage {
                        Text(m).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section { HomeInsightCard() }

            if vm.isDemo {
                Section {
                    Toggle("Riding", isOn: Binding(get: { vm.demoRiding }, set: { vm.setDemoRiding($0) }))
                    Toggle("Charging", isOn: Binding(get: { vm.demoCharging }, set: { vm.setDemoCharging($0) }))
                } header: {
                    Text("Demo")
                } footer: {
                    Text("Simulated scooter — drive the battery, speed and charging to see the app react.")
                }
            }

            Section("Now") {
                ForEach(ReadingsDisplay.headline(vm.readings, advertisedID: vm.advertisedID, metric: vm.useMetric), id: \.label) { row in
                    LabeledContent(row.label.localized, value: row.value)
                }
            }

            Section {
                NavigationLink { NavigateView() } label: { Label("Navigate", systemImage: "location.north.line.fill") }
                NavigationLink { RideView() } label: { Label("Ride", systemImage: "speedometer") }
                NavigationLink { RidesListView(scooter: vm.rideScooter) } label: {
                    HStack {
                        Label("Rides", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                        Spacer()
                        if recorder.isRecording {
                            HStack(spacing: 5) {
                                Circle().fill(recorder.state == .paused ? Theme.orange : Theme.danger).frame(width: 8, height: 8)
                                Text(recorder.state == .paused ? "Paused" : "Recording")
                            }
                            .font(.footnote).foregroundStyle(Theme.muted)
                        }
                        else if rideCount > 0 { Text("\(rideCount)").foregroundStyle(Theme.muted) }
                    }
                }
                NavigationLink { BatteryView() } label: {
                    HStack {
                        Label("Battery & charging", systemImage: charging ? "battery.100percent.bolt" : "battery.75percent")
                        Spacer()
                        if charges.current != nil { Text("Logging charge").font(.footnote).foregroundStyle(Theme.ok) }
                    }
                }
                NavigationLink { SettingsControlView() } label: { Label("Settings & controls", systemImage: "slider.horizontal.3") }
                if !vm.isDemo {
                    NavigationLink { MaintenanceView() } label: {
                        HStack {
                            Label("Maintenance", systemImage: "wrench.and.screwdriver")
                            Spacer()
                            let due = vm.readings.serial.map { maintenance.dueCount(for: Session.normalizedSerial($0), odometerKm: vm.readings.odometerKm) } ?? 0
                            if due > 0 {
                                Text("\(due) due").font(.footnote).foregroundStyle(Theme.orange)
                            }
                        }
                    }
                }
                NavigationLink { DetailView() } label: { Label("All readings", systemImage: "list.bullet") }
            }

            Section {
                NavigationLink { FindMyInfoView() } label: { Label("Find My, PIN & proximity", systemImage: "location.circle") }
                NavigationLink { AppSettingsView() } label: { Label("App settings", systemImage: "gearshape") }
            }

            // Beta testers only: a guided check that tells the developer how Cruisr does on their model.
            if TestFlightBuild.isActive, !vm.isDemo {
                Section {
                    NavigationLink { ModelCheckView() } label: { Label("Help test this model", systemImage: "checklist") }
                } footer: {
                    Text("A 5-minute guided check. It sends the developer what your \(vm.modelName) reports, never your key, serial or location.")
                }
            }

            if let s = vm.currentSaved {
                Section {
                    Button { newName = s.name; renaming = true } label: { Label("Rename scooter", systemImage: "pencil") }
                }
            }

            if let s = vm.currentSaved, vm.canShare(s) {
                Section {
                    Button { sharing = s } label: { Label("Share with family", systemImage: "person.2") }
                } footer: {
                    Text("Give someone in your family their own key to this scooter in Cruisr. They can't pass it on.")
                }
            }

            // A shared scooter can't be released from here: that would take it away from its owner.
            if !vm.isDemo, vm.currentSaved?.shared != true {
                Section {
                    NavigationLink { ReleaseView() } label: {
                        Label("Release / unbind scooter", systemImage: "link.badge.minus")
                            .foregroundStyle(Theme.danger)
                    }
                } footer: {
                    Text("Hands the scooter back so the NAVEE app (or a new key) can own it.")
                }
            }
        }
        .navigationTitle(vm.displayName)
        // Tap the title for a menu with Rename.
        .toolbarTitleMenu {
            if let s = vm.currentSaved {
                Button { newName = s.name; renaming = true } label: { Label("Rename", systemImage: "pencil") }
            }
        }
        .alert("Rename scooter", isPresented: $renaming) {
            TextField("Name", text: $newName)
            Button("Save") { if let s = vm.currentSaved { vm.rename(s, to: newName) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(vm.currentSaved?.shared == true ? "Only on this iPhone. Leave it empty to use the owner's name again."
                                                 : "Phones you've shared it with see the new name too.")
        }
        .sheet(item: $sharing) { s in ShareScooterView(scooter: s) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(vm.isDemo ? "Exit demo" : "Disconnect") { vm.disconnectByPerson() }
            }
            if !vm.isDemo, vm.savedScooters.count > 1 {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        ForEach(vm.savedScooters.filter { $0.serial != vm.currentSaved?.serial }) { s in
                            Button { vm.switchTo(s) } label: {
                                Label("Switch to \(s.name)", systemImage: "arrow.left.arrow.right")
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.left.arrow.right.circle")
                    }
                    .accessibilityLabel("Switch scooter")
                }
            }
        }
    }
}

/// Big, unambiguous lock state: the padlock shows what the scooter IS (closed + red = locked, open + green =
/// unlocked); the caption under it says what a tap will DO.
struct LockControl: View {
    var locked: Bool?
    var toggle: () -> Void
    @State private var pending = false

    private var isLocked: Bool { locked ?? false }
    private var tint: Color { locked == nil ? Theme.muted : (isLocked ? Theme.danger : Theme.ok) }

    var body: some View {
        Button {
            pending = true
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            toggle()
        } label: {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(tint.opacity(0.15))
                    Circle().strokeBorder(tint, lineWidth: 3)
                    Image(systemName: isLocked ? "lock.fill" : "lock.open.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(tint)
                        .symbolReplaceTransition()
                    if pending { ProgressView().offset(y: 46) }
                }
                .frame(width: 112, height: 112)
                Text(locked == nil ? "Lock status unknown" : (isLocked ? "Locked" : "Unlocked"))
                    .font(.title3.weight(.bold)).foregroundStyle(Theme.text)
                Text(isLocked ? "Tap to unlock" : "Tap to lock")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 6)
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: locked)
        .task(id: locked) { pending = false }     // a fresh lock reading ends the spinner
        .accessibilityLabel(locked == nil ? "Lock status unknown" : (isLocked ? "Scooter locked" : "Scooter unlocked"))
        .accessibilityHint(isLocked ? "Double-tap to unlock" : "Double-tap to lock")
    }
}

private extension View {
    /// Animated padlock swap on iOS 17+, plain swap before that.
    @ViewBuilder func symbolReplaceTransition() -> some View {
        if #available(iOS 17.0, *) { self.contentTransition(.symbolEffect(.replace)) } else { self }
    }
}
