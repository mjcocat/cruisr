import SwiftUI

/// A circular battery gauge: a colored ring that fills with charge, the percentage in the middle, and a
/// bolt when charging. Pure SwiftUI shapes — no assets.
struct BatteryGauge: View {
    var percent: Int?
    var charging: Bool = false
    var subtitle: String? = nil
    /// Diameter in points; the ring and the number scale with it (Home uses the full 180).
    var size: CGFloat = 180

    private var k: CGFloat { size / 180 }

    private var fraction: Double { Double(max(0, min(100, percent ?? 0))) / 100 }
    private var tint: Color { Theme.battery(percent, charging: charging) }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Theme.outline, style: StrokeStyle(lineWidth: 16 * k, lineCap: .round))
            Circle()
                .trim(from: 0, to: fraction)
                .stroke(tint, style: StrokeStyle(lineWidth: 16 * k, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.5), value: fraction)
            VStack(spacing: 2) {
                if let p = percent {
                    HStack(spacing: 4 * k) {
                        if charging { Image(systemName: "bolt.fill").foregroundStyle(Theme.ok) }
                        Text("\(p)").font(.system(size: 52 * k, weight: .semibold, design: .rounded))
                            .foregroundStyle(Theme.text)
                        Text("%").font(.system(size: 20 * k)).foregroundStyle(Theme.muted).offset(y: 6 * k)
                    }
                } else {
                    ProgressView()
                }
                if let subtitle {
                    // Kept inside the ring: each " · " part on its own line ("charging" / "25m to 100%"), and
                    // shrunk a little rather than spilling over the ring at larger text sizes.
                    Text(subtitle.replacingOccurrences(of: " · ", with: "\n"))
                        .font(.callout).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: size * 0.68)
                }
            }
        }
        .frame(width: size, height: size)
        .padding(8 * k)
    }
}

#Preview {
    VStack(spacing: 24) {
        BatteryGauge(percent: 78, charging: false, subtitle: "about 31 km")
        BatteryGauge(percent: 42, charging: true, subtitle: "charging")
    }
    .padding()
}
