import SwiftUI
import NaveeCore

/// The "miles to empty" bar. One glance answers "do I make it?":
///
///   18.4 mi to empty                         arrive 31%
///   [██████████████████████▒▒▒▒░░░░░░░░░░░]
///                     ⚑ 9.8 mi
///
/// The fill is how far the charge reaches *along this route* (hills, wind and pace included); the hatched
/// tail is the reserve; the flag is the destination. Flag inside the fill = you make it. Flag past the
/// fill = you don't, and the gap is how far short you'd be.
struct RangeBar: View {
    var forecast: RangeForecast?
    var reservePercent: Double
    var batteryPercent: Double?
    var metric: Bool
    var stale = false

    private var tint: Color {
        guard let f = forecast else { return Theme.muted }
        switch f.verdict.severity { case 0: return Theme.ok; case 1: return Theme.orange; default: return Theme.danger }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                if let f = forecast {
                    Text(NavDistance.short(f.rangeToEmptyM, metric: metric))
                        .font(.system(.title3, design: .rounded)).fontWeight(.semibold).foregroundStyle(tint)
                        .monospacedDigit()
                    Text("to empty").font(.subheadline).foregroundStyle(Theme.muted)
                } else {
                    Text("Range unavailable").font(.subheadline).foregroundStyle(Theme.muted)
                }
                Spacer()
                if let f = forecast {
                    Text("arrive \(max(0, Int(f.arrivalPercent.rounded())))%")
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(f.arrivalPercent < reservePercent ? Theme.danger : Theme.text)
                }
            }

            GeometryReader { geo in
                let w = geo.size.width
                let f = forecast
                let empty = f?.rangeToEmptyM ?? 0
                let dest = f?.remainingM ?? 0
                let scale = max(1000, max(empty, dest) * 1.08)
                let fillW = w * min(1, empty / scale)
                // Reserve tail: the last reserve/battery fraction of the reachable distance.
                let reserveFrac = (batteryPercent ?? 0) > 0 ? min(1, reservePercent / batteryPercent!) : 0
                let reserveW = fillW * reserveFrac
                let destX = w * min(1, dest / scale)
                let short = dest > empty

                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raised)
                    if short {
                        // The stretch you can't cover, outlined in red.
                        Capsule().strokeBorder(Theme.danger.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                            .frame(width: destX)
                    }
                    Capsule().fill(tint.gradient)
                        .overlay(alignment: .trailing) {
                            // Reserve: still in the pack, but not counted on.
                            Stripes().stroke(Theme.bg.opacity(0.55), lineWidth: 2)
                                .background(Theme.bg.opacity(0.25))
                                .frame(width: max(0, reserveW))
                        }
                        .clipShape(Capsule())
                        .frame(width: max(0, fillW))
                }
                .frame(height: 14)
                .overlay(alignment: .topLeading) {
                    if f != nil {
                        VStack(spacing: 1) {
                            Rectangle().fill(Theme.text).frame(width: 2, height: 22)
                            Image(systemName: "flag.checkered").font(.caption2).foregroundStyle(Theme.text)
                        }
                        .offset(x: destX - 1, y: -4)
                    }
                }
                .animation(.easeInOut(duration: 0.6), value: fillW)
                .animation(.easeInOut(duration: 0.6), value: destX)
            }
            .frame(height: 36)

            HStack {
                if let f = forecast {
                    Text("Destination \(NavDistance.short(f.remainingM, metric: metric))")
                    Text("·")
                    Text(whPerDistance(f))
                }
                Spacer()
                if stale { Label("last reading", systemImage: "antenna.radiowaves.left.and.right.slash") }
            }
            .font(.caption).foregroundStyle(Theme.muted).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    private func whPerDistance(_ f: RangeForecast) -> String {
        metric ? "\(Int(f.whPerKm.rounded())) Wh/km" : "\(Int((f.whPerKm * 1.609344).rounded())) Wh/mi"
    }

    private var accessibilityText: String {
        guard let f = forecast else { return "Range unavailable" }
        return "\(NavDistance.short(f.rangeToEmptyM, metric: metric)) to empty. Destination \(NavDistance.short(f.remainingM, metric: metric)). Arriving with \(max(0, Int(f.arrivalPercent.rounded()))) percent."
    }
}

/// Diagonal hatching for the reserve zone.
private struct Stripes: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var x = -rect.height
        while x < rect.width {
            p.move(to: CGPoint(x: x, y: rect.height))
            p.addLine(to: CGPoint(x: x + rect.height, y: 0))
            x += 6
        }
        return p
    }
}

/// Colour-coded headline under the route preview / during navigation.
struct VerdictLabel: View {
    var forecast: RangeForecast
    var metric: Bool

    var body: some View {
        let p = parts
        Label(p.text, systemImage: p.icon).foregroundStyle(p.color).font(.subheadline.weight(.semibold))
    }

    private var parts: (icon: String, color: Color, text: String) {
        switch forecast.verdict {
        case .comfortable: return ("checkmark.circle.fill", Theme.ok, "Plenty of charge for this trip")
        case .tight: return ("exclamationmark.circle.fill", Theme.orange, "You'll make it, with little to spare")
        case .slowDown(let v):
            return ("tortoise.fill", Theme.danger, "Ride under \(NavigationSession.speedText(v, metric: metric)) to make it")
        case .cannotReach: return ("bolt.slash.fill", Theme.danger, "Not enough charge to get there")
        }
    }
}

#Preview {
    VStack(spacing: 28) {
        RangeBar(forecast: RangeForecast(remainingM: 15_800, neededWh: 230, arrivalPercent: 31, rangeToEmptyM: 29_600,
                                         reserveHitM: nil, verdict: .comfortable, consumptionFactor: 1), reservePercent: 5,
                 batteryPercent: 64, metric: false)
        RangeBar(forecast: RangeForecast(remainingM: 15_800, neededWh: 230, arrivalPercent: -9, rangeToEmptyM: 12_100,
                                         reserveHitM: 10_900, verdict: .cannotReach(shortM: 2_000), consumptionFactor: 1.1),
                 reservePercent: 5, batteryPercent: 22, metric: false)
    }
    .padding().background(Theme.surface)
}
