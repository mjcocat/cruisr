import SwiftUI
import NaveeCore

/// Connected home: big battery, lock/unlock, headline readings, and a link to full detail.
struct HomeView: View {
    @EnvironmentObject var vm: ScooterViewModel

    private var locked: Bool { vm.readings.locked ?? false }

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    if let b = vm.readings.batteryPercent {
                        Text("\(b)%").font(.system(size: 56, weight: .semibold, design: .rounded))
                        if let range = vm.readings.remainingRangeKm {
                            Text("about \(Int(range)) km range").foregroundStyle(.secondary)
                        }
                    } else {
                        ProgressView().padding()
                        Text("Reading…").foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            }

            Section {
                Button {
                    vm.setLocked(!locked)
                } label: {
                    Label(locked ? "Unlock" : "Lock",
                          systemImage: locked ? "lock.open.fill" : "lock.fill")
                        .frame(maxWidth: .infinity)
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(locked ? .green : .blue)
            } footer: {
                if let l = vm.readings.locked {
                    Text("Currently \(l ? "locked" : "unlocked")")
                }
            }

            Section("Now") {
                ForEach(ReadingsDisplay.headline(vm.readings, advertisedID: vm.advertisedID), id: \.label) { row in
                    LabeledContent(row.label, value: row.value)
                }
            }

            Section {
                NavigationLink("All readings & settings") { DetailView() }
            }
        }
        .navigationTitle(vm.modelName)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Disconnect") { vm.disconnect() }
            }
        }
    }
}
