import SwiftUI
import NaveeCore

/// A tick-mark speedometer: a ring of radial ticks that light up to the current speed, with a big readout
/// in the middle and a "Speed · unit" caption above it. Ticks run from the lower-left clockwise over the
/// top to the lower-right, leaving a gap at the bottom. Pure SwiftUI; colours come from Theme.
struct SpeedGauge: View {
    var speedKmh: Double
    var maxKmh: Double = 40
    var metric: Bool = true

    private let tickCount = 56
    private let startDeg = 225.0     // first tick, lower-left
    private let sweepDeg = 270.0     // 90° gap centred on the bottom

    private var fraction: Double { min(1, max(0, speedKmh / (maxKmh > 0 ? maxKmh : 40))) }

    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                ForEach(0..<tickCount, id: \.self) { i in
                    tick(i, size: size)
                }
                VStack(spacing: size * 0.01) {
                    Text("Speed · \(Units.speedUnit(metric))")
                        .font(.caption).tracking(2)
                        .foregroundStyle(Theme.muted)
                    Text(String(format: "%.0f", Units.speedValue(speedKmh, metric: metric)))
                        .font(.system(size: size * 0.32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.text)
                }
            }
            .frame(width: size, height: size)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func tick(_ i: Int, size: CGFloat) -> some View {
        let t = Double(i) / Double(tickCount - 1)     // 0…1 along the active arc
        let angle = startDeg + t * sweepDeg
        let active = t <= fraction + 0.0001
        // The tick right at the current speed gets the brighter accent; the trail behind it is dimmer accent.
        let isHead = active && t > fraction - (1.0 / Double(tickCount))
        return RoundedRectangle(cornerRadius: 1.5)
            .fill(active ? (isHead ? Theme.accentText : Theme.accent) : Theme.outline)
            .frame(width: size * 0.012, height: size * 0.06)
            .offset(y: -size * 0.46)
            .rotationEffect(.degrees(angle))
            .animation(.easeOut(duration: 0.25), value: fraction)
    }
}

#Preview {
    SpeedGauge(speedKmh: 23, maxKmh: 40)
        .frame(height: 260)
        .padding()
        .background(Color.black)
}
