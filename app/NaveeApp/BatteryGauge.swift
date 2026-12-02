import SwiftUI

/// A circular battery gauge: a colored ring that fills with charge, the percentage in the middle, and a
/// bolt when charging. Pure SwiftUI shapes — no assets.
struct BatteryGauge: View {
    var percent: Int?
    var charging: Bool = false
    var subtitle: String? = nil

    private var fraction: Double { Double(max(0, min(100, percent ?? 0))) / 100 }
    private var tint: Color {
        guard let p = percent else { return .gray }
        if charging { return .green }
        switch p { case ..<15: return .red; case ..<35: return .orange; default: return .green }
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.15), style: StrokeStyle(lineWidth: 16, lineCap: .round))
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.5), value: fraction)
            VStack(spacing: 2) {
                if let p = percent {
                    HStack(spacing: 4) {
                        if charging { Image(systemName: "bolt.fill").foregroundStyle(.green) }
                        Text("\(p)").font(.system(size: 52, weight: .semibold, design: .rounded))
                        Text("%").font(.title3).foregroundStyle(.secondary).offset(y: 6)
                    }
                } else {
                    ProgressView()
                }
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .frame(width: 180, height: 180)
        .padding(8)
    }
}

#Preview {
    VStack(spacing: 24) {
        BatteryGauge(percent: 78, charging: false, subtitle: "about 31 km")
        BatteryGauge(percent: 42, charging: true, subtitle: "charging")
    }
    .padding()
}
