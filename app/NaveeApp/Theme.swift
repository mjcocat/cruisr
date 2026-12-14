import SwiftUI

/// Cruisr uses a dark-first palette: near-black page, soft rounded cards, one teal brand accent, and semantic
/// greens/ambers/reds for status (charge, lock, speed). The teal matches the app icon's wheels.
enum Theme {
    static let bg       = Color(hex: 0x111211)   // page
    static let surface  = Color(hex: 0x1F201E)   // card
    static let raised   = Color(hex: 0x2A2B28)   // raised control
    static let text     = Color(hex: 0xF4F5F0)
    static let muted    = Color(hex: 0x9A9C95)
    static let dim       = Color(hex: 0x878982)
    static let accent   = Color(hex: 0x20D3A3)   // Cruisr teal (icon wheels)
    static let accentText = Color(hex: 0x74ECCB) // teal text on dark
    static let ok       = Color(hex: 0x5FCB7E)   // confirmed-good green
    static let blue     = Color(hex: 0x8FC2FF)
    static let orange   = Color(hex: 0xE8A23A)
    static let outline  = Color(hex: 0x3A3B37)
    static let danger   = Color(hex: 0xFF6B6E)

    /// Battery ring colour by level (Volt: green healthy, amber low, red critical; green while charging).
    static func battery(_ percent: Int?, charging: Bool) -> Color {
        if charging { return ok }
        guard let p = percent else { return muted }
        switch p { case ..<15: return danger; case ..<35: return orange; default: return ok }
    }

    /// Drive-mode colour (Sport red, Eco/Drive green, Walk/other plain, last-known grey).
    static func driveMode(_ label: String, live: Bool) -> Color {
        if !live { return muted }
        let l = label.uppercased()
        if l.contains("SPORT") { return danger }
        if l.contains("ECO") || l.contains("DRIVE") { return ok }
        return text
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}

/// Draws its content once per `key`, skipping the redraws its parent does on every status frame. For menus:
/// an open Menu whose view is rebuilt flashes its text. Actions inside still run against live state (they call
/// the view model), only what's shown is frozen until the key changes.
struct Frozen<Content: View>: View, Equatable {
    let key: String
    @ViewBuilder let content: () -> Content

    static func == (a: Self, b: Self) -> Bool { a.key == b.key }
    var body: some View { content() }
}

