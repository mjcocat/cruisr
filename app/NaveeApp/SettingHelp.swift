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
        case "hill_start_assist":
            return "In Walk mode, the motor helps you push the scooter along at walking speed."
        case "parking_assist":
            return "Extra power for steep climbs: in Sport mode, hold the Boost button at full throttle going uphill."
        case "hill_descent_control":
            return "Holds your speed down on steep descents without you having to brake."
        case "low_power":
            return "When the battery drops below 20%, the scooter limits its top speed so the charge lasts longer. Above 20% it rides normally."
        case "line_light":
            return "The light strips on the scooter: on or off, a mode (always on, on with the headlight, or breathing), and a color for normal riding and one for Boost."
        case "star_light":
            return "The star lights on the scooter: on or off, a mode (always on, on with the headlight, or breathing), and a color for normal riding and one for Boost."
        case "overspeed_control":
            return "The official NAVEE app's Overspeed Control setting. Cruisr sends the same command the app does; the scooter's manual describes what it does on your model."
        case "dual_drive":
            return "Ride on one motor or both. One motor is gentler and easier on the battery; both give more pull and grip."
        case "long_range_mode":
            return "The official NAVEE app's Long Range Mode, which favors range over performance. Cruisr sends the same command the app does."
        case "prompt_tone":
            return "The beep the scooter plays when a setting changes."
        case "ambient_light_mode", "logo_light", "daytime_light":
            return "Off, on, or on whenever the headlight is on."
        case "turn_sound":
            return "The ticking sound while a turn signal is on."
        case "display_units":
            return "Kilometers or miles on the dash. Cruisr follows this setting so the app always matches the dash."
        case "range_algorithm":
            return "How the dash estimates range: from the battery's rated figure (Theoretical), from how you've actually been riding, or for a particular riding mode. Cruisr's map range follows it too."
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
            return "The ST3 Pro's ambient light only shows while the headlight is on (turn it on at the scooter, or use Auto-sensing headlight in the dark). Strip and star lights set to With headlight do the same."
        case .preferences:
            return "Display units also set how Cruisr shows speeds and distances, so the app always matches the dash."
        default:
            return nil
        }
    }

    static let flask = "A flask marks a control the official app sends for this model but no one has confirmed on one yet. Try those one at a time with the scooter stopped. Changes are only sent when the scooter has just reported it's stopped."
}
