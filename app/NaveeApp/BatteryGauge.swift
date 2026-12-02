import SwiftUI

/// A circular battery gauge: a colored ring that fills with charge, the percentage in the middle, and a
/// bolt when charging. Pure SwiftUI shapes — no assets.
struct BatteryGauge: View {
    var percent: Int?
    var charging: Bool = false
    var subtitle: String? = nil

    private var fraction: Double { Double(max(0, min(100, percent ?? 0))) / 100 }
    private var tint: Color { Theme.battery(percent, charging: charging) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.outline, style: StrokeStyle(lineWidth: 16, lineCap: .round))
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 16, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.5), value: fraction)
            VStack(spacing: 2) {
                if let p = percent {
                    HStack(spacing: 4) {
                        if charging { Image(systemName: "bolt.fill").foregroundStyle(Theme.ok) }
                        Text("\(p)").font(.system(size: 52, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.text)
                        Text("%").font(.title3).foregroundStyle(Theme.muted).offset(y: 6)
                    }
                } else {
                    ProgressView()
                }
                if let subtitle { Text(subtitle).font(.callout).foregroundStyle(Theme.muted) }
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
