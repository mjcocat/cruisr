import SwiftUI
import NaveeCore

/// Trip + range bar. The bar is the trip: start on the left, destination flag near the right.
///
///   30.6 mi to empty                               arrive 69%
///   [░░░░░░🛴████████████████████████████████⚑███››]
///   40% of trip · 0.4 mi to go                        29 Wh/mi
///
/// - 🛴 moves along as you ride (share of the route completed); the part behind it is dimmed.
/// - Green is how far the remaining charge reaches from where you are, along this route (hills, wind and
///   pace included). It turns amber/red when the margin is thin or short. The hatched end is the reserve.
/// - ›› at the right edge: the charge reaches well past the destination.
/// - If the green stops before ⚑, the dashed red stretch is the part you can't reach.
struct RangeBar: View {
    var forecast: RangeForecast?
    var reservePercent: Double
    var batteryPercent: Double?
    var metric: Bool
    var stale = false
    /// Distance already ridden along the route, m.
    var progressM: Double = 0

    private var tint: Color {
        guard let f = forecast else { return Theme.muted }
        switch f.verdict.severity { case 0: return Theme.ok; case 1: return Theme.orange; default: return Theme.danger }
    }

    private var totalM: Double { progressM + (forecast?.remainingM ?? 0) }
    private var tripFraction: Double { totalM > 0 ? min(1, progressM / totalM) : 0 }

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
                // Bar length = the trip, plus a little room past the flag.
                let scale = max(1, totalM * 1.12)
                let x: (Double) -> CGFloat = { m in w * CGFloat(min(1, max(0, m / scale))) }
                let riderX = x(progressM)
                let destX = x(totalM)
                let emptyAt = progressM + (f?.rangeToEmptyM ?? 0)
                let emptyX = x(emptyAt)
                let overflow = emptyAt > scale
                let reserveFrac = (batteryPercent ?? 0) > 0 ? min(1, reservePercent / batteryPercent!) : 0
                let reserveX = x(emptyAt - (f?.rangeToEmptyM ?? 0) * reserveFrac)
                let short = f.map { $0.rangeToEmptyM < $0.remainingM } ?? false

                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.raised)
                    // Ridden so far.
                    Capsule().fill(Theme.outline).frame(width: riderX)
                    if f != nil {
                        // Charge reach from here.
                        Rectangle().fill(tint.gradient)
                            .overlay(alignment: .trailing) {
                                if !overflow {
                                    Stripes().stroke(Theme.bg.opacity(0.55), lineWidth: 2)
                                        .background(Theme.bg.opacity(0.25))
                                        .frame(width: max(0, emptyX - max(riderX, reserveX)))
                                }
                            }
                            .frame(width: max(0, emptyX - riderX))
                            .offset(x: riderX)
                        if short {
                            Rectangle().strokeBorder(Theme.danger.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                                .frame(width: max(0, destX - emptyX))
                                .offset(x: emptyX)
                        }
                    }
                }
                .frame(height: 14)
                .clipShape(Capsule())
                .overlay(alignment: .trailing) {
                    if overflow {
                        Image(systemName: "chevron.right.2").font(.caption2.weight(.heavy))
                            .foregroundStyle(Theme.bg.opacity(0.8)).padding(.trailing, 5)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if f != nil {
                        // Destination flag.
                        VStack(spacing: 1) {
                            Rectangle().fill(Theme.text).frame(width: 2, height: 22)
                            Image(systemName: "flag.checkered").font(.caption2).foregroundStyle(Theme.text)
                        }
                        .offset(x: destX - 1, y: -4)
                    }
                }
                .overlay(alignment: .topLeading) {
                    // You.
                    Image(systemName: "scooter")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.text)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Theme.accent))
                        .overlay(Circle().strokeBorder(Theme.bg, lineWidth: 2))
                        .offset(x: min(max(0, riderX - 12), w - 24), y: -5)
                }
                .animation(.easeInOut(duration: 0.8), value: riderX)
                .animation(.easeInOut(duration: 0.8), value: emptyX)
            }
            .frame(height: 36)

            HStack {
                if let f = forecast {
                    Text("\(Int((tripFraction * 100).rounded()))% of trip")
                    Text("·")
                    Text("\(NavDistance.short(f.remainingM, metric: metric)) to go")
                }
                Spacer()
                if stale { Label("last reading", systemImage: "antenna.radiowaves.left.and.right.slash") }
                else if let f = forecast { Text(whPerDistance(f)) }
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
        return "\(Int((tripFraction * 100).rounded())) percent of the trip done. \(NavDistance.short(f.remainingM, metric: metric)) to go. \(NavDistance.short(f.rangeToEmptyM, metric: metric)) to empty. Arriving with \(max(0, Int(f.arrivalPercent.rounded()))) percent."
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
