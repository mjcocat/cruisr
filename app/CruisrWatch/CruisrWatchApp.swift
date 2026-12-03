import SwiftUI

@main
struct CruisrWatchApp: App {
    @StateObject private var model = WatchModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environmentObject(model)
                .onChange(of: scenePhase) { _, phase in if phase == .active { model.refresh() } }
        }
    }
}

enum WatchTheme {
    static let accent = Color(red: 0x20 / 255, green: 0xD3 / 255, blue: 0xA3 / 255)
    static let warn = Color(red: 1.0, green: 0.72, blue: 0.27)
    static let bad = Color(red: 1.0, green: 0.36, blue: 0.36)

    static func battery(_ pct: Int?) -> Color {
        guard let pct else { return .gray }
        if pct <= 10 { return bad }
        if pct <= 25 { return warn }
        return accent
    }
}
