import SwiftUI
import NaveeCore

/// Read-only full detail: every reading the scooter reported, grouped. Writing settings (charge limit,
/// lights, proximity, etc.) is deferred until the protocol is confirmed on real hardware.
struct DetailView: View {
    @EnvironmentObject var vm: ScooterViewModel

    var body: some View {
        List {
            ForEach(ReadingsDisplay.sections(vm.readings, advertisedID: vm.advertisedID, metric: vm.useMetric), id: \.title) { section in
                Section(section.title.localized) {
                    ForEach(section.rows, id: \.label) { row in
                        LabeledContent(row.label.localized, value: row.value)
                    }
                }
            }
        }
        .navigationTitle("Details")
        .navigationBarTitleDisplayMode(.inline)
    }
}
