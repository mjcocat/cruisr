# Cruisr

**An iPhone app for NAVEE electric scooters.** Lock and unlock, see battery and range at a glance, change your
scooter's settings, navigate with a range check that tells you whether you'll make it, and record every ride
on a map coloured by speed. No account, no cloud: Cruisr talks to your scooter directly over Bluetooth.

Supported scooters: **NAVEE ST3 Pro** and **NAVEE UT5 Max**. Other NAVEE models connect with read-only
readings and lock/unlock.

## Screenshots

Running on an ST3 Pro (Dec 2026). Map areas and identifiers are blurred.

<table>
  <tr>
    <td align="center" width="33%"><img src="docs/screenshots/connect.png" width="260" alt="Connect screen with a locked owner key and a saved scooter"><br><sub><b>Connect</b>: saved scooters and a locked owner key</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/home.png" width="260" alt="Home screen with battery ring and lock button"><br><sub><b>Home</b>: battery, range and one-tap lock</sub></td>
    <td align="center" width="33%"><img src="docs/screenshots/home-menu.png" width="260" alt="Home screen menu with Navigate, Ride, Settings and readings"><br><sub><b>At a glance</b>: drive mode, navigation and controls</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/settings-controls.png" width="260" alt="Settings with lock, proximity unlock, cruise control and start speed"><br><sub><b>Controls</b>: security and ride settings, confirmed by the scooter</sub></td>
    <td align="center"><img src="docs/screenshots/settings-lights.png" width="260" alt="Lights settings with ambient light animation and color"><br><sub><b>Lights</b>: tail light, auto headlight and ambient light</sub></td>
    <td align="center"><img src="docs/screenshots/readings.png" width="260" alt="Detailed battery and ride readings"><br><sub><b>Readings</b>: battery health, voltage, current and trip</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/screenshots/navigate.png" width="260" alt="Route preview with a range check"><br><sub><b>Navigate</b>: route preview with a charge check and round trip</sub></td>
    <td align="center"><img src="docs/screenshots/navigation.png" width="260" alt="Turn-by-turn navigation with range bar"><br><sub><b>Turn by turn</b>: arrival time, live speed and range left</sub></td>
    <td align="center"><img src="docs/screenshots/ride.png" width="260" alt="Ride dashboard over a map"><br><sub><b>Ride</b>: speedometer, trip and odometer</sub></td>
  </tr>
</table>

## What it does

- **At a glance:** battery ring, range, speed, drive mode and one-tap lock. Saved scooters reconnect with
  one tap.
- **Ride recording:** rides record automatically once you're moving (or start one yourself). Each ride gets a
  map of your route coloured by speed, distance, moving time, average and top speed, energy used and
  efficiency, battery used, climbing, stops, charts along the ride, time in speed zones, mile or kilometre
  splits, and GPX export.
- **Navigation with a range check:** turn-by-turn directions with a "miles to empty" bar. The estimate counts
  your speed, hills, wind and temperature, warns you (by voice too) if you won't make it, and tells you what
  speed will get you there.
- **Settings:** top speed, start speed, cruise control, traction control, energy recovery, acceleration,
  display units, range estimate, tail light, auto-sensing headlight, turn signal sound, and the ST3 Pro's
  ambient light (animation and colour).
- **Security:** lock and unlock, proximity unlock, and the handlebar PIN (set it, change it, see it, turn it
  off).
- **All readings:** voltage, current, power, battery temperature and health, charge cycles, odometer,
  firmware versions and more.
- **Apple Watch:** battery, range and lock/unlock on your wrist, start or finish a ride recording, and the
  next turn while navigating. Your iPhone stays connected to the scooter and relays to the Watch.
- **Demo mode:** try the whole app with a simulated scooter, no hardware needed.

Cruisr and the official NAVEE app can both be used with the same scooter (just not connected at the same
time: the scooter accepts one Bluetooth connection at a time).

## Install

Cruisr isn't on the App Store yet. To put it on your iPhone today you build it with Xcode on a Mac (free; a
free Apple ID is enough):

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

## Get your owner key

Your scooter only obeys its owner. The "owner key" is your NAVEE account's user ID in a form the scooter
understands. You need it once; after that Cruisr connects with no account or internet.

### The easy way: read your user ID with Proxyman

This is how we got the owner key for our ST3 Pro. The key you get is the same one the official app uses, so
Cruisr and the NAVEE app both keep working on the same scooter, with nothing to release.

1. Set up the scooter in the official **NAVEE** app first, if you haven't.
2. Install **Proxyman – Capture HTTPS** from the App Store (the free tier is enough). It captures your
   phone's own traffic through an on-device VPN: no Mac and no jailbreak.
3. Follow Proxyman's one-time setup: install its certificate (Settings → General → VPN & Device Management →
   trust the Proxyman profile), then turn on full trust for it in Settings → General → About → Certificate
   Trust Settings.
4. Start capturing in Proxyman. Open the NAVEE app, **sign out, then sign back in**: the fresh login is the
   response that carries your user ID.
5. In Proxyman, filter for the NAVEE login host (`lj.naveetech.com`, or the sign-in request to any
   `*.naveetech.com` host) and open the **login** request. In the **Response** body, find **`userId`**, a
   number up to 10 digits long.
6. In Cruisr, open **How do I get my owner key?**, type the number into **NAVEE account user ID** and tap
   **Use this ID**. With the CLI: `swift run navee key-from-id <userId>`.
7. Delete Proxyman and remove its certificate afterward if you like.

Your password never leaves the NAVEE app, and the user ID is your own account's data. If you enter a wrong
number, the scooter simply refuses the key; nothing changes on it. Full details, including the other
routes, are in [docs/owner-key-ios.md](docs/owner-key-ios.md).

Other ways to get the key (making a new one for a scooter that has no owner yet, capturing it over the air,
or borrowing an Android phone once) are in [docs/owner-key-ios.md](docs/owner-key-ios.md).

## First connection

1. Make sure the NAVEE app isn't connected to the scooter (close it, or turn the scooter off and on).
2. Open Cruisr and enter your owner key.
3. Tap **Scan for scooters**, pick yours, and confirm. Cruisr saves it, and next time it reconnects without a
   scan.
4. When iOS asks, allow Bluetooth, and location access for navigation and ride recording. Choose **Always**
   if you want rides recorded automatically with Cruisr closed.

## Privacy

Everything stays on your iPhone. Your owner key is kept in the iOS Keychain, rides are stored in the app's own
files, and Cruisr has no servers, accounts, analytics or tracking. Location is used only for navigation and
for recording your rides. Map searches and directions go through Apple Maps, and route elevation comes from
Open-Meteo. Full policy: [docs/PRIVACY.md](docs/PRIVACY.md).

## Safety

Cruisr only sends a change when the scooter has just reported that it's stopped, sends one change at a time,
and checks the scooter confirms it. Settings that nobody has confirmed on your model yet are marked with a
flask. There are no firmware or reset commands, and releasing the scooter needs a deliberate confirmation.
Ride carefully and follow your local rules; you're responsible for how you use your scooter.

## Questions and feedback

Found a bug or have an idea? [Open an issue](https://github.com/mjcocat/cruisr/issues). Building or extending
Cruisr? See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## Attribution

Protocol, readings decoding, owner-key logic and the test vectors are ported from **Volt** by JJRicks
(<https://github.com/JJRicks/volt>), MIT-licensed. Cruisr carries the same license (see [LICENSE](LICENSE)). Volt and this project
are independent community work, not affiliated with or endorsed by NAVEE. NAVEE is a trademark of its
owner, used here only to say which scooters Cruisr works with.
