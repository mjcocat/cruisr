# App Store listing (copy into App Store Connect)

## App information

| Field | Value |
| --- | --- |
| Name (30) | Cruisr for NAVEE Scooters |
| Subtitle (30) | Ride, record, lock and charge |
| Bundle ID | com.mjcocat.naveeios |
| SKU | cruisr-ios |
| Primary language | English (U.S.) |
| Primary category | Navigation |
| Secondary category | Utilities |
| Price | Free |
| Age rating | 4+ (answer "None" to every content question; no web access, no user content) |
| Privacy policy URL | https://github.com/mjcocat/cruisr/blob/main/docs/PRIVACY.md |
| Support URL | https://github.com/mjcocat/cruisr/issues |
| Support email | cruisr@niiice.com |
| Marketing URL | https://github.com/mjcocat/cruisr |
| Copyright | 2026 Michael Cocat |

## App privacy (the "nutrition label")

Since 1.4, **You → Contact us** and **You → Crash reports** can send data to the developer, so the 1.2 answer
("Data Not Collected") no longer fits. Neither meets all of Apple's optional-disclosure criteria
(<https://developer.apple.com/support/app-privacy-on-the-app-store>). Declare, none used for tracking:

| Data type | Purpose | Linked to identity | Where |
| --- | --- | --- | --- |
| Email Address | App Functionality | Yes | Contact us, if typed |
| Customer Support | App Functionality | Yes | Contact us |
| Crash Data | App Functionality | No | Crash reports, if sent |
| Other Diagnostic Data | App Functionality | No | Freeze reports, app and iPhone model |

Keep `app/NaveeApp/PrivacyInfo.xcprivacy` the same as this table.

## Promotional text (170)

Record every ride on a map coloured by speed, see time to full while charging, and check speed and battery
right from your Lock Screen.

## Description (4000)

Cruisr is a fast, private companion app for NAVEE electric scooters. It talks to your scooter directly over
Bluetooth, with no ads and no tracking.

Works with NAVEE models from the V25 and EasyRide series to the GT, XT, NT, ST and UT lines. Tested on the ST3
Pro and UT5 Max; on other models, settings not yet confirmed are clearly marked.

AT A GLANCE
• Battery, range, speed and drive mode
• Slide to lock and unlock
• Add the cards you want to your home screen
• Live Activity: speed, battery and range on your Lock Screen and in the Dynamic Island

RIDE RECORDING
• Rides record automatically once you're moving, or start one yourself
• Your route on a map coloured by speed
• Distance, moving time, average and top speed, climbing and stops
• Energy used, efficiency and battery used per ride
• Charts of speed, elevation, battery and power, time in speed zones, mile or kilometre splits
• Export any ride as GPX

RANGE MAP AND NAVIGATION
• See how far your charge reaches along real roads and paths, one way or there and back
• Find coffee, parks, trails and more, coloured by whether you can get there and back
• Plan routes with up to five stops, and prefer bike paths, roads, or paths and trails
• See what a different battery level would reach
• Turn-by-turn directions with a "miles to empty" bar
• Accounts for your speed, hills, wind and temperature
• Warns you, by voice too, if you won't make it, and tells you what speed will get you there

CHARGING AND BATTERY HEALTH
• Time to full with a finish time, learned from your own charges
• Every charge logged: energy added, charging power and speed
• Measured battery capacity over time, so you can see how your pack is ageing
• Cruisr Intelligence: range, efficiency and battery insights worked out on your iPhone

SETTINGS
• Top speed, start speed, cruise control, traction control, energy recovery, acceleration
• Tail light, auto-sensing headlight, turn signal sound
• Ambient light animation and colour (ST3 Pro); strip and star lights (UT5 MAX)
• Hill assist: walk assist, power assist, hill descent control
• Low battery mode
• Overspeed control, long range mode and dual motor, on the models that have them
• Display units and range estimate
• Proximity unlock and the handlebar PIN

MORE
• Every reading: voltage, current, power, battery temperature and health, odometer, firmware
• Several scooters: give them names and switch between them
• Share a scooter with your family by QR code or link
• Maintenance reminders by distance or time
• Optional Face ID lock
• Demo mode: try the whole app with a simulated scooter

Cruisr only sends a change when your scooter reports it's stopped, and it checks that the scooter confirms
every change.

To set up, sign in to your own NAVEE account once, or set up a scooter that has no owner yet. After that, Cruisr
controls your scooter without an account or internet. Maps, directions and weather need a connection.

Cruisr is independent and not affiliated with or endorsed by NAVEE. NAVEE is a trademark of its owner.
Use at your own risk: changing settings can void your scooter's warranty and may not be legal where you ride.
Terms: https://github.com/mjcocat/cruisr/blob/main/docs/DISCLAIMER.md

## Keywords (100)

scooter,e-scooter,electric scooter,ST3,UT5,ride tracker,battery,lock,range,speedometer,GPX,charging

## What's New

Not needed for the first App Store release. Cruisr hasn't been released there yet, so 1.4 will be the first.

## App Review information

- Sign-in required: **No**
- Contact: your name and phone; email cruisr@niiice.com (App Store Connect fills these from the account, so
  change the email there)
- **Notes:**

> Cruisr controls NAVEE electric scooters over Bluetooth Low Energy. Reviewing without a scooter: on the first
> screen tap **Try demo mode**. Demo mode runs the entire app against a built-in simulated scooter: battery,
> lock/unlock, settings, ride and charging toggles (on the demo card), the Rides tab (tap "Add a sample ride")
> and You → Battery and charging.
>
> Setup: the user signs in to their own NAVEE account (Sign in with NAVEE), enters their own NAVEE user ID, or
> sets up a scooter that has no owner. A NAVEE scooter that already has an owner rejects a different key.
>
> Release this scooter (You tab): a connected owner can clear their own scooter's owner record so it can be set up again. The
> scooter must already accept the user's key and be stopped, and the user must type RELEASE to confirm. Cruisr
> does not flash firmware.
>
> You → Contact us and You → Crash reports send data to the developer only when the user taps Send.
>
> Location (including Always) is used for turn-by-turn navigation and to record the user's rides in the
> background; Bluetooth background mode keeps the scooter connection while riding; audio background mode speaks
> turn-by-turn directions.
>
> Cruisr is independent community software (MIT-licensed) and is not affiliated with NAVEE; NAVEE is used only
> to name the scooters it works with.

## Screenshots

`docs/appstore/screenshots/` holds six 1206 × 2622 images (iPhone with Dynamic Island, medium display: the required size). They show the
pre-1.4 layout, so replace them before submitting 1.4. Map screens are left out until
there are clean ride-detail screenshots without personal locations.
