# Cruisr

**An iPhone app for NAVEE electric scooters.** Lock and unlock, see battery and range at a glance, change your
scooter's settings, navigate with a range check that tells you whether you'll make it, and record every ride
on a map coloured by speed. No account, no cloud: Cruisr talks to your scooter directly over Bluetooth.

> **Public beta:** Cruisr 1.4 is in TestFlight. The public invite link will be posted here as soon as Apple
> finishes its beta review. Until then you can build it yourself (see [Install](#install)).

Supported scooters: **every NAVEE model Cruisr recognises**, from the V25 and EasyRide series to the GT, XT, NT,
ST and UT lines. **Tested on the NAVEE ST3 Pro and UT5 Max.** Other models get the settings NAVEE's own app
offers for them, following the open-source [Volt](https://github.com/JJRicks/volt) app; a setting nobody has
confirmed on your model yet is marked with a flask in the app. Have a model we haven't tested? The TestFlight
build's **Help test this model** check sends us what we need to confirm it.

## Screenshots

Running on a UT5 Max, version 1.4 (Dec 2026). Planned from public spots in downtown Chicago; personal places
are blurred.

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/home-locked.png" width="260" alt="Scooter tab: battery ring, range and slide to unlock"><br><sub><b>Scooter</b>: battery, range and slide to unlock</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/home-unlocked.png" width="260" alt="Scooter tab just after unlocking, ready to ride"><br><sub><b>Unlocked</b>: confirmed by the scooter, ready to ride</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/range-map.png" width="260" alt="Range map around downtown Chicago following real roads and the lakeshore"><br><sub><b>Range map</b>: how far your charge reaches, along real roads</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/places.png" width="260" alt="Coffee shops near Millennium Park coloured by range, with a what-if battery level"><br><sub><b>Places</b>: coffee, parks, trails and more, coloured by range</sub></td>
    <td align="center"><img src="docs/screenshots/place-card.png" width="260" alt="Place card: enough charge to get there and back, with Route here and Start here"><br><sub><b>Can I get there?</b> There and back, at a glance</sub></td>
    <td align="center"><img src="docs/screenshots/route-preview.png" width="260" alt="Route preview with a charge check and round trip"><br><sub><b>Route check</b>: hills, wind and your battery, before you go</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/settings.png" width="260" alt="Settings tab with lock, proximity unlock, cruise control, top speed and start speed"><br><sub><b>Settings</b>: security and ride settings, confirmed by the scooter</sub></td>
    <td align="center"><img src="docs/screenshots/settings-lights.png" width="260" alt="Battery, lights and sound settings"><br><sub><b>Lights and battery</b>: charge limit, lights and sounds</sub></td>
    <td align="center"><img src="docs/screenshots/rides.png" width="260" alt="Rides tab with monthly totals and rides from two scooters"><br><sub><b>Rides</b>: every ride, for each of your scooters</sub></td>
  </tr>
</table>

## What it does

- **At a glance:** battery ring, range, speed, drive mode and one-tap lock. Saved scooters reconnect with
  one tap, and if the scooter has switched itself off, Cruisr asks you to turn it on.
- **Siri, Shortcuts, Control Center and widgets:** say "Lock my scooter with Cruisr", ask "Scooter battery
  in Cruisr", or start and finish a ride, with Siri or the Shortcuts app. There's a lock button for Control
  Center and a battery widget for the Home and Lock Screen.
- **Family sharing:** share a scooter with someone in your family from a QR code or link. They get full
  control of that one scooter on their own iPhone, but can't pass it on to anyone else. Invites expire after
  24 hours.
- **Charging:** like Volt, every charge is logged (how long it took, energy added, how fast each part went),
  with a time-to-full estimate that learns from your charges and a measured battery health. Cruisr can keep
  the scooter on while it charges, and alert you when a charge reaches your chosen level or the battery runs
  low. Scheduled charging on the UT5 Max (start at a set time; still being confirmed).
- **Cruisr Intelligence:** Cruisr interprets your readings instead of just showing them, entirely on your
  iPhone. It tracks battery capacity and ageing from your charges, and the range you've lost as the battery ages.
  It learns your real range from your last rides and checks a trip against it. It finds your most efficient
  speed, tells you when range or charging speed changes, and keeps personal records and riding streaks. No
  account and no cloud AI: it works from data Cruisr already keeps.
- **Stays connected:** if iOS closes Cruisr in the background, it reconnects when the scooter wakes, so ride
  and charge recording carry on.
- **Maintenance reminders:** tire pressure, brakes, the folding mechanism and anything else you add, by
  distance or time.
- **Ride recording:** rides record automatically once you're moving (or start one yourself), and end when
  you lock the scooter (or Cruisr asks). Each ride gets a
  map of your route coloured by speed, distance, moving time, average and top speed, energy used and
  efficiency, battery used, climbing, stops, charts along the ride, time in speed zones, mile or kilometre
  splits, and GPX export.
- **Navigation with a range check:** turn-by-turn directions with a "miles to empty" bar. The estimate counts
  your speed, hills, wind and temperature, warns you (by voice too) if you won't make it, and tells you what
  speed will get you there.
- **Range map:** a map of how far your charge reaches from where you are, one way or there and back, following
  real Apple Maps routes (bike paths and trails on iOS 26) with hills and today's wind. Find places to ride to
  (coffee, parks, beaches, trails and about 30 more kinds), coloured by whether you can get there and back.
  Pick which scooter you're planning for, and slide the battery to see what a different charge would reach
  ("if I charge to 90%"). Works with the scooter off, from its last reading.
- **Settings:** every setting has an (i) button that explains what it does. Top speed, start speed, cruise control, traction control, energy recovery, acceleration,
  display units, range estimate, tail light, auto-sensing headlight, turn signal sound, and the ST3 Pro's
  ambient light (animation and colour).
- **Security:** lock and unlock, proximity unlock, and the handlebar PIN (set it, change it, see it, turn it
  off).
- **All readings:** voltage, current, power, battery temperature and health, charge cycles, odometer,
  firmware versions and more.
- **iCloud sync (optional):** rides, charge history, maintenance reminders and saved scooters stay the same
  on all your iPhones and iPads, in your private iCloud. Your owner key goes in iCloud Keychain (end-to-end
  encrypted), so a new iPhone is ready to ride with no setup.
- **Apple Watch:** battery, range, lock and unlock, ride recording and the next turn on your wrist (new, not
  yet tested on a real Watch).
- **Languages:** English, German, French, Spanish, Italian and Dutch, following your iPhone's language.
- **Demo mode:** try the whole app with a simulated scooter, no hardware needed.

Cruisr and the official NAVEE app can both be used with the same scooter (just not connected at the same
time: the scooter accepts one Bluetooth connection at a time).

## Install

**TestFlight (easiest):** install Apple's free **TestFlight** app, then open the Cruisr beta link (posted at
the top of this page once the public beta opens). Updates arrive automatically.

**Build it yourself:** with Xcode on a Mac (free; a free Apple ID is enough):

1. Install **Xcode** from the Mac App Store.
2. Download this repository (green **Code** button → **Download ZIP**, or `git clone`).
3. Open `app/NaveeApp.xcodeproj` in Xcode.
4. Select the **NaveeApp** target → **Signing & Capabilities**, choose your Apple ID as the **Team**, and
   change the **Bundle Identifier** to something unique (for example `com.yourname.cruisr`).
5. Plug in your iPhone, pick it as the run destination at the top of Xcode, and press **Run** (⌘R).
6. The first time, iOS asks you to trust the developer: on the iPhone open **Settings → General → VPN & Device
   Management** and trust your Apple ID. Turn on **Developer Mode** too if iOS asks for it.

Requires an iPhone on iOS 18 or later. With a free Apple ID, apps you build yourself stop opening after 7
days; press Run in Xcode again to renew it (a paid developer account lasts a year).

## Set up your scooter

A NAVEE scooter only answers to its owner: it holds one **owner key** and ignores any other. Cruisr needs that
key once, so you have to already own the scooter and have it with you. After that Cruisr connects over
Bluetooth with no account or internet. On the Connect screen tap **Get my owner key** and pick one option:

**Option 1 · Recommended — your scooter is already set up in the NAVEE app.** Tap **Sign in with NAVEE** and
enter your own NAVEE email, password and the picture code. Cruisr signs in to NAVEE's server once, the same
way the NAVEE app does, and reads back *your own* account's key, so both apps keep working on the scooter.
Your password goes only to NAVEE over HTTPS, is used for that one sign-in, and is never saved. Cruisr can't
read anyone else's account, and it can't take over a scooter that's set up to someone else.

> Sign in to NAVEE with Apple, Google or Facebook and have no password? If you already know your NAVEE
> account's numeric user ID, open **Already know your NAVEE user ID?** under Option 1 and type it in.

**Option 2 — your scooter isn't linked to any account yet** (new, or reset in the NAVEE app). Tap **Set up as
new**. Cruisr makes a fresh key and the scooter adopts it the first time you connect — exactly what the NAVEE
app does when you add a new scooter. A scooter that already belongs to an account keeps its owner and won't
take the new key, so this can't be used on someone else's scooter.

## Share with family

On the scooter's Home screen tap **Share with family**. Cruisr shows a QR code and a link (valid for 24
hours). The other person scans the code with their iPhone camera, or opens the link, and their Cruisr adds
the scooter with full control. A shared scooter can't be shared again, and you can remove it from their
phone by having them tap **Forget**. If you ever change your owner key, shared copies stop working.

## First connection

1. Make sure the NAVEE app isn't connected to the scooter (close it, or turn the scooter off and on).
2. Open Cruisr and get your owner key (above).
3. Tap **Scan for scooters**, pick yours, and confirm. Cruisr saves it, and next time you just tap it under
   **Your scooters**. If it doesn't connect, check the scooter is switched on: NAVEE scooters turn
   themselves off after a while.
4. When iOS asks, allow Bluetooth, and location access for navigation and ride recording. Choose **Always**
   if you want rides recorded automatically with Cruisr closed. Allow notifications for battery alerts,
   maintenance reminders and the "End ride?" prompt.

## Privacy

Everything stays on your iPhone unless you turn on iCloud sync, which keeps your rides, charges, reminders and
saved scooters in your own private iCloud, and your owner key in end-to-end encrypted iCloud Keychain. Your owner key is kept in the iOS Keychain, rides are stored in the app's own
files, and Cruisr has no servers, accounts, analytics or tracking. The only exception is the optional
**Sign in with NAVEE**, which sends your NAVEE email and password straight to NAVEE's own server once to look
up your user ID; nothing from it is stored except the key. Location is used only for navigation and
for recording your rides. Map searches and directions go through Apple Maps, terrain heights come from the public AWS Terrain Tiles
set, and weather from Open-Meteo. Full policy: [docs/PRIVACY.md](docs/PRIVACY.md).

## Safety

Cruisr only sends a change when the scooter has just reported that it's stopped, sends one change at a time,
and checks the scooter confirms it. Settings that nobody has confirmed on your model yet are marked with a
flask. There are no firmware or reset commands, and releasing the scooter needs a deliberate confirmation.
Ride carefully and follow your local rules; you're responsible for how you use your scooter.

## Disclaimer

Cruisr is unofficial and not affiliated with NAVEE. You use it at your own risk: changing settings changes how
your scooter rides, can void its warranty, and may not be legal where you ride, and many controls haven't been
tested on every model. See the full [terms of use and disclaimer](docs/DISCLAIMER.md), which the app also asks
you to accept on first launch.

## Questions and feedback

Found a bug or have an idea? [Open an issue](https://github.com/mjcocat/cruisr/issues). Building or extending
Cruisr? See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Attribution

Protocol, readings decoding, owner-key logic and the test vectors are ported from **Volt** by JJRicks
(<https://github.com/JJRicks/volt>), MIT-licensed. Cruisr carries the same license (see [LICENSE](LICENSE)). Volt and this project
are independent community work, not affiliated with or endorsed by NAVEE. NAVEE is a trademark of its
owner, used here only to say which scooters Cruisr works with.
