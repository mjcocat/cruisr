import ActivityKit
import WidgetKit
import SwiftUI

private let teal = Color(red: 0x20 / 255, green: 0xD3 / 255, blue: 0xA3 / 255)
private let green = Color(red: 0x5F / 255, green: 0xCB / 255, blue: 0x7E / 255)
private let amber = Color(red: 0xE8 / 255, green: 0xA2 / 255, blue: 0x3A / 255)
private let red = Color(red: 0xFF / 255, green: 0x6B / 255, blue: 0x6E / 255)

private func batteryColor(_ pct: Int?, charging: Bool) -> Color {
    if charging { return green }
    guard let p = pct else { return .secondary }
    return p < 15 ? red : (p < 35 ? amber : green)
}

/// Speed, battery and range while riding or navigating, and time to full while charging, on the Lock Screen
/// and in the Dynamic Island.
struct CruisrLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CruisrActivityAttributes.self) { context in
            LockScreenView(state: context.state, name: context.attributes.scooterName)
                .activityBackgroundTint(Color.black.opacity(0.75))
                .activitySystemActionForegroundColor(teal)
        } dynamicIsland: { context in
            let s = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    BatteryBadge(pct: s.batteryPct, charging: s.charging).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    PrimaryValue(state: s).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(title(s, context.attributes.scooterName)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    DetailLine(state: s).padding(.horizontal, 6)
                }
            } compactLeading: {
                HStack(spacing: 3) {
                    Image(systemName: s.charging ? "bolt.fill" : modeSymbol(s.mode)).foregroundStyle(s.charging ? green : teal)
                    if let p = s.batteryPct { Text("\(p)%").foregroundStyle(batteryColor(p, charging: s.charging)) }
                }
                .font(.caption.weight(.semibold))
            } compactTrailing: {
                CompactTrailing(state: s)
            } minimal: {
                ZStack {
                    Circle().trim(from: 0, to: Double(s.batteryPct ?? 0) / 100)
                        .stroke(batteryColor(s.batteryPct, charging: s.charging), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: s.charging ? "bolt.fill" : modeSymbol(s.mode)).font(.caption2).foregroundStyle(teal)
                }
            }
            .keylineTint(teal)
        }
    }
}

private func modeSymbol(_ m: CruisrActivityAttributes.Mode) -> String {
    switch m { case .riding: return "scooter"; case .navigating: return "location.north.line.fill"; case .charging: return "bolt.fill" }
}

private func title(_ s: CruisrActivityAttributes.ContentState, _ name: String) -> String {
    switch s.mode {
    case .riding: return "Riding · \(name)"
    case .navigating: return "Navigating · \(name)"
    case .charging: return "Charging · \(name)"
    }
}

private struct LockScreenView: View {
    let state: CruisrActivityAttributes.ContentState
    let name: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title(state, name), systemImage: modeSymbol(state.mode))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(teal).lineLimit(1)
                Spacer()
                if let start = state.timerStart, state.mode == .riding {
                    Text(timerInterval: start...Date.distantFuture, countsDown: false)
                        .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing).frame(maxWidth: 80)
                }
            }
            HStack(alignment: .center, spacing: 16) {
                PrimaryValue(state: state, large: true)
                Spacer()
                VStack(alignment: .trailing, spacing: 4) {
                    BatteryBadge(pct: state.batteryPct, charging: state.charging)
                    if let r = state.range { Text(r).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            DetailLine(state: state)
        }
        .padding(16)
        .foregroundStyle(.white)
    }
}

/// Speed while riding/navigating; time to full (or %) while charging.
private struct PrimaryValue: View {
    let state: CruisrActivityAttributes.ContentState
    var large = false

    var body: some View {
        if state.mode == .charging {
            if let end = state.timerEnd, end > .now {
                VStack(alignment: large ? .leading : .trailing, spacing: 0) {
                    Text(timerInterval: Date.now...end, countsDown: true)
                        .font(large ? .system(size: 38, weight: .semibold, design: .rounded) : .title3.weight(.semibold))
                        .monospacedDigit()
                        .frame(maxWidth: large ? 160 : 90, alignment: large ? .leading : .trailing)
                    Text("to full").font(.caption2).foregroundStyle(.secondary)
                }
            } else {
                Text("\(state.batteryPct ?? 0)%").font(large ? .system(size: 38, weight: .semibold, design: .rounded) : .title3.weight(.semibold))
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(state.speed.map { String(format: "%.0f", $0) } ?? "—")
                    .font(large ? .system(size: 44, weight: .semibold, design: .rounded) : .title2.weight(.semibold))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                Text(state.speedUnit).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BatteryBadge: View {
    let pct: Int?
    let charging: Bool
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: charging ? "battery.100percent.bolt" : batterySymbol)
                .foregroundStyle(batteryColor(pct, charging: charging))
            Text(pct.map { "\($0)%" } ?? "—").font(.headline.monospacedDigit())
        }
    }
    private var batterySymbol: String {
        guard let p = pct else { return "battery.0percent" }
        switch p { case ..<13: return "battery.0percent"; case ..<38: return "battery.25percent"; case ..<63: return "battery.50percent"; case ..<88: return "battery.75percent"; default: return "battery.100percent" }
    }
}

private struct DetailLine: View {
    let state: CruisrActivityAttributes.ContentState
    var body: some View {
        HStack(spacing: 6) {
            if let v = state.detailValue { Text(v).font(.subheadline.weight(.bold)).foregroundStyle(teal) }
            if let d = state.detail { Text(d).font(.subheadline).lineLimit(1) }
            Spacer(minLength: 0)
        }
    }
}

private struct CompactTrailing: View {
    let state: CruisrActivityAttributes.ContentState
    var body: some View {
        switch state.mode {
        case .charging:
            if let end = state.timerEnd, end > .now {
                Text(timerInterval: Date.now...end, countsDown: true).monospacedDigit().frame(maxWidth: 52)
                    .font(.caption.weight(.semibold))
            } else {
                Text("\(state.batteryPct ?? 0)%").font(.caption.weight(.semibold))
            }
        case .navigating where state.detailValue != nil:
            Text(state.detailValue!).font(.caption.weight(.semibold)).foregroundStyle(teal)
        default:
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(state.speed.map { String(format: "%.0f", $0) } ?? "—").font(.caption.weight(.bold)).monospacedDigit()
                Text(state.speedUnit).font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
    }
}
