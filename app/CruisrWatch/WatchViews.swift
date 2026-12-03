import SwiftUI

/// Not connected → a short hint; connected → pages for the scooter, the ride and (while navigating) the next turn.
struct WatchRootView: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        NavigationStack {
            if model.snapshot.isConnected && !model.isStale {
                TabView {
                    if model.snapshot.navigating { NavPage() }
                    ScooterPage()
                    RidePage()
                }
                .tabViewStyle(.verticalPage)
            } else {
                NotConnectedView()
            }
        }
    }
}

// MARK: Scooter: battery, range, lock

struct ScooterPage: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        let s = model.snapshot
        VStack(spacing: 8) {
            BatteryRing(pct: s.batteryPct, charging: s.charging)
                .frame(width: 92, height: 92)
            if let range = s.range {
                Text(range).font(.footnote).foregroundStyle(.secondary)
            }
            LockButton()
            if let notice = model.notice ?? s.message {
                Text(notice).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
            }
        }
        .navigationTitle(s.scooterName)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct BatteryRing: View {
    let pct: Int?
    let charging: Bool

    var body: some View {
        let color = WatchTheme.battery(pct)
        ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: 9)
            Circle()
                .trim(from: 0, to: CGFloat(max(0, min(100, pct ?? 0))) / 100)
                .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                if charging {
                    Image(systemName: "bolt.fill").font(.caption2).foregroundStyle(color)
                }
                Text(pct.map { "\($0)%" } ?? "--")
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(pct.map { "Battery \($0) percent\(charging ? ", charging" : "")" } ?? "Battery unknown")
    }
}

struct LockButton: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        let locked = model.snapshot.locked ?? false
        let busy = model.pending == .lock || model.pending == .unlock
        Button {
            model.send(locked ? .unlock : .lock)
        } label: {
            HStack(spacing: 6) {
                if busy {
                    ProgressView().frame(width: 18, height: 18)
                } else {
                    Image(systemName: locked ? "lock.fill" : "lock.open.fill")
                }
                Text(busy ? (locked ? "Unlocking" : "Locking") : (locked ? "Unlock" : "Lock"))
            }
            .frame(maxWidth: .infinity)
        }
        .tint(locked ? WatchTheme.accent : WatchTheme.warn)
        .disabled(busy || model.snapshot.locked == nil)
    }
}

// MARK: Ride: record and live stats

struct RidePage: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        let s = model.snapshot
        let busy = model.pending == .startRide || model.pending == .finishRide
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(s.speed.map { String(format: "%.0f", $0) } ?? "--")
                    .font(.system(size: 44, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                Text(s.speedUnit).font(.footnote).foregroundStyle(.secondary)
            }
            if s.recording {
                HStack {
                    if let start = s.rideStartedAt {
                        Label { Text(start, style: .timer).monospacedDigit() } icon: { Image(systemName: "timer") }
                    }
                    Spacer()
                    if let d = s.rideDistance { Text(d).monospacedDigit() }
                }
                .font(.footnote)
                Button(role: .destructive) { model.send(.finishRide) } label: {
                    Label(busy ? "Saving…" : "Finish ride", systemImage: "stop.fill").frame(maxWidth: .infinity)
                }
                .disabled(busy)
            } else {
                Text("Not recording").font(.footnote).foregroundStyle(.secondary)
                Button { model.send(.startRide) } label: {
                    Label(busy ? "Starting…" : "Record ride", systemImage: "record.circle").frame(maxWidth: .infinity)
                }
                .tint(WatchTheme.accent)
                .disabled(busy)
            }
        }
        .navigationTitle("Ride")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Navigation: next turn

struct NavPage: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        let s = model.snapshot
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: NavPage.symbol(for: s.navTurn))
                    .font(.title2).foregroundStyle(WatchTheme.accent)
                Text(s.navTurnDistance ?? "")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            Text(s.navTurn ?? "Starting route…").font(.headline).lineLimit(3)
            Spacer(minLength: 0)
            HStack {
                if let a = s.navArrival { Text(a) }
                Spacer()
                if let p = s.batteryPct { Text("\(p)%").foregroundStyle(WatchTheme.battery(p)) }
            }
            .font(.footnote).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .navigationTitle("Navigate")
        .navigationBarTitleDisplayMode(.inline)
    }

    static func symbol(for instruction: String?) -> String {
        let t = (instruction ?? "").lowercased()
        if t.hasPrefix("arrived") || t.contains("destination") { return "flag.checkered" }
        if t.contains("u-turn") { return "arrow.uturn.down" }
        if t.contains("slight left") || t.contains("bear left") || t.contains("keep left") { return "arrow.up.left" }
        if t.contains("slight right") || t.contains("bear right") || t.contains("keep right") { return "arrow.up.right" }
        if t.contains("left") { return "arrow.turn.up.left" }
        if t.contains("right") { return "arrow.turn.up.right" }
        return "arrow.up"
    }
}

// MARK: Not connected

struct NotConnectedView: View {
    @EnvironmentObject var model: WatchModel

    var body: some View {
        let s = model.snapshot
        ScrollView {
            VStack(spacing: 8) {
                Image(systemName: "scooter")
                    .font(.system(size: 34)).foregroundStyle(WatchTheme.accent)
                Text(s.link == .connecting ? "Connecting…" : "Not connected").font(.headline)
                Text(model.phoneReachable
                     ? "Open Cruisr on your iPhone and connect to your scooter."
                     : "Bring your iPhone close and open Cruisr.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let pct = s.batteryPct, s.updatedAt > .distantPast {
                    Text("\(s.scooterName): \(pct)% · \(s.updatedAt, style: .relative) ago")
                        .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
            .padding(.top, 4)
        }
        .navigationTitle("Cruisr")
    }
}
