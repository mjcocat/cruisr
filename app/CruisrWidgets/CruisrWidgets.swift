import WidgetKit
import SwiftUI
import AppIntents

// MARK: Battery widget (Home Screen and Lock Screen)

struct ScooterEntry: TimelineEntry {
    let date: Date
    let snapshot: ScooterSnapshot?
}

struct ScooterTimeline: TimelineProvider {
    func placeholder(in context: Context) -> ScooterEntry { ScooterEntry(date: Date(), snapshot: .placeholder) }

    func getSnapshot(in context: Context, completion: @escaping (ScooterEntry) -> Void) {
        completion(ScooterEntry(date: Date(), snapshot: context.isPreview ? .placeholder : ScooterSnapshot.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ScooterEntry>) -> Void) {
        // The app reloads the widget when the readings change; this just refreshes "last seen" now and then.
        let entry = ScooterEntry(date: Date(), snapshot: ScooterSnapshot.load())
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(30 * 60))))
    }
}

private let teal = Color(red: 0x20 / 255, green: 0xD3 / 255, blue: 0xA3 / 255)

struct ScooterBatteryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ScooterEntry

    private var s: ScooterSnapshot? { entry.snapshot }
    private var fraction: Double { Double(s?.batteryPercent ?? 0) / 100 }
    private var percent: String { s?.batteryPercent.map { "\($0)%" } ?? "—" }

    var body: some View {
        switch family {
        case .accessoryCircular:
            Gauge(value: fraction) {
                Image(systemName: s?.charging == true ? "bolt.fill" : "scooter")
            } currentValueLabel: {
                Text(s?.batteryPercent.map(String.init) ?? "—")
            }
            .gaugeStyle(.accessoryCircular)
        case .accessoryInline:
            Label("\(s?.name ?? "Scooter") \(percent)", systemImage: s?.locked == true ? "lock.fill" : "scooter")
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 2) {
                Label(s?.name ?? "Scooter", systemImage: s?.locked == true ? "lock.fill" : "lock.open")
                    .font(.headline)
                Text(s?.rangeText.map { "\(percent) · \($0)" } ?? percent)
                Gauge(value: fraction) { EmptyView() }.gaugeStyle(.accessoryLinearCapacity)
            }
        default:
            small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "scooter").foregroundStyle(teal)
                Spacer()
                if s?.charging == true { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                if let locked = s?.locked { Image(systemName: locked ? "lock.fill" : "lock.open").foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            Text(percent).font(.system(size: 34, weight: .semibold, design: .rounded))
            ProgressView(value: fraction).tint(fraction < 0.2 ? .red : teal)
            Text(s?.rangeText ?? " ").font(.caption).foregroundStyle(.secondary)
            Text(s.map { $0.connected ? $0.name : String(localized: "Last seen \($0.updated.formatted(.relative(presentation: .named)))") }
                 ?? String(localized: "Open Cruisr to connect"))
                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
    }
}

struct ScooterBatteryWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ScooterBattery", provider: ScooterTimeline()) { entry in
            ScooterBatteryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Scooter battery")
        .description("Battery, range and lock state from the last time Cruisr was connected.")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

// MARK: Control Center lock toggle (iOS 18)

struct ScooterLockValue: ControlValueProvider {
    var previewValue: Bool { true }
    func currentValue() async throws -> Bool { ScooterSnapshot.load()?.locked ?? true }
}

struct ScooterLockControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "com.mjcocat.naveeios.lock", provider: ScooterLockValue()) { locked in
            ControlWidgetToggle("Scooter", isOn: locked, action: ScooterLockControlIntent()) { isOn in
                Label(isOn ? "Locked" : "Unlocked", systemImage: isOn ? "lock.fill" : "lock.open.fill")
            }
            .tint(teal)
        }
        .displayName("Scooter lock")
        .description("Lock or unlock your scooter. Opens Cruisr to send it.")
    }
}
