import SwiftUI
import NaveeCore

/// A 240° speedometer arc that fills to the current speed, with the number in the middle. Pure SwiftUI.
struct SpeedGauge: View {
    var speedKmh: Double
    var maxKmh: Double = 40
    var metric: Bool = true

    private let sweep = 0.75   // fraction of the circle used (270°)
    private var fraction: Double { min(1, max(0, speedKmh / maxKmh)) }

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(Theme.outline, style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
            Circle()
                .trim(from: 0, to: sweep * fraction)
                .stroke(
                    AngularGradient(colors: [Theme.ok, Theme.orange, Theme.accent], center: .center,
                                    startAngle: .degrees(135), endAngle: .degrees(135 + 270 * fraction)),
                    style: StrokeStyle(lineWidth: 18, lineCap: .round))
                .rotationEffect(.degrees(135))
                .animation(.easeOut(duration: 0.4), value: fraction)
            VStack(spacing: 0) {
                Text(String(format: "%.0f", Units.speedValue(speedKmh, metric: metric)))
                    .font(.system(size: 60, weight: .bold, design: .rounded))
                    .monospacedDigit().foregroundStyle(Theme.text)
                Text(Units.speedUnit(metric)).font(.headline).foregroundStyle(Theme.muted)
            }
        }
        .frame(width: 220, height: 220)
    }
}

#Preview { SpeedGauge(speedKmh: 23, maxKmh: 40).padding() }
