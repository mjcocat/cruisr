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

**Data Not Collected.** Cruisr has no servers, analytics or tracking; location, rides and the owner key never
leave the iPhone. (Apple Maps, AWS Terrain Tiles and Open-Meteo requests are covered by those services' own policies and don't
count as collection by the app.)

## Promotional text (170)

Record every ride on a map coloured by speed, see time to full while charging, and check speed and battery
right from your Lock Screen.

## Description (4000)

Cruisr is a fast, private companion app for NAVEE electric scooters. It talks to your scooter directly over
Bluetooth: no account, no cloud, no tracking.

Works with NAVEE models from the V25 and EasyRide series to the GT, XT, NT, ST and UT lines. Tested on the ST3
Pro and UT5 Max; on other models, settings not yet confirmed are clearly marked.

AT A GLANCE
• Battery, range, speed and drive mode
• One-tap lock and unlock
• Live Activity: speed, battery and range on your Lock Screen and in the Dynamic Island

RIDE RECORDING
• Rides record automatically once you're moving, or start one yourself
• Your route on a map coloured by speed
• Distance, moving time, average and top speed, climbing and stops
• Energy used, efficiency and battery used per ride
• Charts of speed, elevation, battery and power, time in speed zones, mile or kilometre splits
• Export any ride as GPX

NAVIGATION WITH A RANGE CHECK
• Turn-by-turn directions with a "miles to empty" bar
• Accounts for your speed, hills, wind and temperature
• Warns you, by voice too, if you won't make it, and tells you what speed will get you there

CHARGING AND BATTERY HEALTH
• Time to full with a finish time, learned from your own charges
• Every charge logged: energy added, charging power and speed
• Measured battery capacity over time, so you can see how your pack is ageing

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
• Optional Face ID lock
• Demo mode: try the whole app with a simulated scooter

Cruisr only sends a change when your scooter reports it's stopped, and it checks that the scooter confirms
every change.

To connect, Cruisr signs in to your own NAVEE account once to confirm you own the scooter, then works without
an account or internet. It only controls a scooter you own and have with you.

Cruisr is independent and not affiliated with or endorsed by NAVEE. NAVEE is a trademark of its owner.
Use at your own risk: changing settings can void your scooter's warranty and may not be legal where you ride.
Terms: https://github.com/mjcocat/cruisr/blob/main/docs/DISCLAIMER.md

## Keywords (100)

scooter,e-scooter,electric scooter,ST3,UT5,ride tracker,battery,lock,range,speedometer,GPX,charging

## What's New (1.1)

Cruisr is now on Apple Watch: check battery and range, lock or unlock, start and finish ride recordings, and
see your next turn while navigating. Your iPhone stays connected to the scooter and relays to your Watch.

## What's New (1.0)

First release.

## App Review information

- Sign-in required: **No**
- Contact: your name and phone; email cruisr@niiice.com (App Store Connect fills these from the account, so
  change the email there)
- **Notes:**

> Cruisr controls NAVEE electric scooters over Bluetooth Low Energy. Reviewing without a scooter: on the first
> screen tap **Try demo mode**. Demo mode runs the entire app against a built-in simulated scooter: battery,
> lock/unlock, settings, ride and charging toggles (on the Home screen), the Rides list (tap "Add a sample
> ride") and Battery & charging (tap "Add sample charges").
>
> Cruisr controls only a scooter the user owns and is physically next to over Bluetooth. It cannot reach any
> scooter remotely and cannot access another person's scooter or NAVEE account. To set up, the user signs in to
> their own NAVEE account (Sign in with NAVEE), which confirms ownership; Cruisr reads only that user's own key
> and then needs no account. A NAVEE scooter holds one owner key and rejects any other, so a scooter already
> set up to someone else will not accept Cruisr's key — the app has no way to override or bypass that. There is
> no firmware flashing, no reset, and no way to connect to a scooter the user hasn't set up. Cruisr has no
> servers and collects no data. Location (including Always) is used for turn-by-turn navigation and to record
> the user's rides in the background; Bluetooth background mode keeps the scooter connection while riding.
>
> Cruisr is independent community software (MIT-licensed) and is not affiliated with NAVEE; NAVEE is used only
> to name the scooters it works with.

## Screenshots

`docs/appstore/screenshots/` holds six 1206 × 2622 images (iPhone with Dynamic Island, medium display: the required size). Map screens are left out until
there are clean ride-detail screenshots without personal locations.
