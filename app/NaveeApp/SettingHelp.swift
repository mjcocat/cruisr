import Foundation
import NaveeCore

extension String {
    /// This text's translation from Localizable.xcstrings, for strings that come from NaveeKit or are built at
    /// runtime (SwiftUI only looks up string literals by itself). Falls back to the English text.
    var localized: String { Bundle.main.localizedString(forKey: self, value: self, table: nil) }
}

/// Plain-language help for each scooter setting (the info button on its row) and for each group of settings
/// (the info button on the group's header). Kept in the app, not NaveeCore: it's wording, not protocol.
enum SettingHelp {
    static func text(for key: String) -> String? {
        switch key {
        case "lock":
            return "Locks the scooter electronically: the motor won't drive and the dash shows a lock. Same as locking it in the NAVEE app. Stop the scooter first."
        case "proximity_key":
            return "Unlocks the scooter by itself when your phone comes near and locks it when you walk away. It needs a handlebar PIN turned on first (Find My, PIN & proximity). The scooter may restart its Bluetooth when you change this; Cruisr reconnects."
        case "lock_expiry":
            return "How long a locked scooter stays switched on before it turns itself off (6, 12 or 24 hours). Turning off ends Cruisr's connection, so a longer time keeps charge logging and Find My running longer, at the cost of a little battery."
        case "cruise_control":
            return "Hold the throttle at a steady speed for a few seconds and the scooter keeps that speed until you brake or touch the throttle again."
        case "traction_control":
            return "Eases off the motor when the rear wheel starts to spin, for example on wet roads or loose gravel."
        case "energy_recovery":
            return "Regenerative braking: how strongly the motor slows you when you let go of the throttle or brake, putting a little energy back into the battery. Higher feels like stronger engine braking."
        case "acceleration":
            return "How hard the scooter pulls away. Eco is gentler and easier on the battery; Turbo is quicker off the line."
        case "maximum_speed":
            return "The scooter's top speed. The controller's regional limit still applies, so a higher choice can be ignored where the law caps speed."
        case "start_speed":
            return "How fast you have to kick off before the motor engages. 0 lets the throttle work from a standstill; higher needs a push first, which some regions require."
        case "speed_limit":
            return "An overall cap on speed in every mode, below the top speed. Off removes the cap. Experimental: the official app doesn't offer it on this model."
        case "drive_speed_limit":
            return "A separate cap for D (Drive) mode only, so Sport stays faster. Off removes it. Experimental: not every scooter honors it, so check the dash after changing it."
        case "charge_limit":
            return "Stops charging at this level. Charging to 80–90% instead of 100% is easier on the battery if you don't need the full range every day."
        case "timed_charging":
            return "When on, a plugged-in scooter waits to charge until the start time set in Battery & charging. Useful for off-peak electricity. Still being confirmed on real charges."
        case "headlight":
            return "Turns the tail light on or off."
        case "auto_sensor":
            return "Turns the headlight on by itself when it gets dark, using the scooter's light sensor."
        case "ambient_light":
            return "The colored deck light: on or off, its animation and its color. It only shows while the headlight is on."
        case "turn_sound":
            return "The ticking sound while a turn signal is on."
        case "display_units":
            return "Kilometers or miles on the dash. Cruisr follows this setting so the app always matches the dash."
        case "range_algorithm":
            return "How the dash estimates range: from the battery's rated figure (Theoretical), from how you've actually been riding, or for a particular riding mode."
        default:
            return nil
        }
    }

    static func note(for group: ScooterSetting.Group) -> String? {
        switch group {
        case .security:
            return "Proximity unlock needs a handlebar PIN turned on first. The scooter may restart its Bluetooth right after you change it; Cruisr reconnects and confirms."
        case .ride:
            return "Changes are only sent when the scooter has just reported it's stopped. Some controls aren't reported back by every scooter; those show the value Cruisr last sent."
        case .lightsSound:
            return "The ambient light only shows while the headlight is on (turn it on at the scooter, or use Auto-sensing headlight in the dark)."
        case .preferences:
            return "Display units also set how Cruisr shows speeds and distances, so the app always matches the dash."
        default:
            return nil
        }
    }

    static let flask = "A flask marks a control the official app sends for this model but no one has confirmed on one yet. Try those one at a time with the scooter stopped. Changes are only sent when the scooter has just reported it's stopped."
}
