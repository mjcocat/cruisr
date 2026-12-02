import SwiftUI
import NaveeCore

/// Connected home: battery gauge, lock/unlock, headline readings, link to settings. In demo mode it also
/// shows Ride/Charge toggles so the simulation can be exercised.
struct HomeView: View {
    @EnvironmentObject var vm: ScooterViewModel

    private var locked: Bool { vm.readings.locked ?? false }
    private var charging: Bool { (vm.readings.chargingStateRaw ?? 0) != 0 || (vm.readings.current ?? 0) < -0.05 }
    private var rangeSubtitle: String? {
        if charging {
            if let m = Estimates.minutesToChargeLimit(percent: vm.readings.batteryPercent,
                                                       limit: vm.readings.chargeLimitPercent,
                                                       amps: vm.readings.current) {
                return "charging · \(Estimates.humanDuration(minutes: m)) to \(vm.readings.chargeLimitPercent ?? 100)%"
            }
            return "charging"
        }
        if let d = Units.distance(vm.readings.remainingRangeKm, metric: vm.readings.metricUnits ?? true, decimals: 0) {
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
                       let text = Units.speed(s, metric: vm.readings.metricUnits ?? true, decimals: 0) {
                        Text(text)
                            .font(.system(.title2, design: .rounded)).fontWeight(.semibold)
                            .foregroundStyle(Theme.ok)
                    }
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    vm.setLocked(!locked)
                } label: {
                    Label(locked ? "Unlock" : "Lock", systemImage: locked ? "lock.open.fill" : "lock.fill")
                        .frame(maxWidth: .infinity).fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(locked ? Theme.ok : Theme.accent)
            } footer: {
                if let l = vm.readings.locked { Text("Currently \(l ? "locked" : "unlocked")") }
            }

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
                ForEach(ReadingsDisplay.headline(vm.readings, advertisedID: vm.advertisedID), id: \.label) { row in
                    LabeledContent(row.label, value: row.value)
                }
            }

            Section {
                NavigationLink { NavigateView() } label: { Label("Navigate", systemImage: "location.north.line.fill") }
                NavigationLink { RideView() } label: { Label("Ride", systemImage: "speedometer") }
                NavigationLink { SettingsControlView() } label: { Label("Settings & controls", systemImage: "slider.horizontal.3") }
                NavigationLink { DetailView() } label: { Label("All readings", systemImage: "list.bullet") }
            }

            Section {
                NavigationLink { FindMyInfoView() } label: { Label("Find My & proximity", systemImage: "location.circle") }
                NavigationLink { AboutView() } label: { Label("About", systemImage: "info.circle") }
            }
        }
        .navigationTitle(vm.modelName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(vm.isDemo ? "Exit demo" : "Disconnect") { vm.disconnect() }
            }
        }
    }
}
