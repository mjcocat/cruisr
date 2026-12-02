import SwiftUI

/// NaveeApp follows Volt's dark-first palette: near-black page, soft rounded cards, one scooter-red accent,
/// and semantic greens/ambers/reds for charge and speed. Hex values are taken from Volt's Ui.java (MIT).
enum Theme {
    static let bg       = Color(hex: 0x111211)   // page
    static let surface  = Color(hex: 0x1F201E)   // card
    static let raised   = Color(hex: 0x2A2B28)   // raised control
    static let text     = Color(hex: 0xF4F5F0)
    static let muted    = Color(hex: 0x9A9C95)
    static let dim       = Color(hex: 0x878982)
    static let accent   = Color(hex: 0xE32B2F)   // scooter red
    static let accentText = Color(hex: 0xFF8A8C)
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

    /// Drive-mode colour (Volt: Sport red, Eco green, Walk/other plain, last-known grey).
    static func driveMode(_ label: String, live: Bool) -> Color {
        if !live { return muted }
        let l = label.uppercased()
        if l.contains("SPORT") { return accent }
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
