# NaveeKit + Cruisr

An iOS app — **Cruisr** (the Xcode target and `app/NaveeApp/` folder keep the name NaveeApp) — and a Swift
package (NaveeKit) for NAVEE scooters (UT5 Max, ST3 Pro) over Bluetooth,
ported from the Android app **Volt** (JJRicks/volt, MIT): the portable core, a built-in simulator, a macOS
command-line tool for hardware checks, and the SwiftUI app.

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

## Status (Dec 2 2026)

- **UT5 Max:** connects, logs in, reads live readings, and **Lock is confirmed on hardware**. The other
  controls send Volt's commands; Volt has confirmed most of them on a UT5 Max, we haven't yet.
- **ST3 Pro:** connects, logs in and reads live on our own scooter. Its settings read back correctly against the
  official app, and its ambient light (`0x5E`) comes from our own capture of the official app. Volt owners have
  confirmed display units, range estimate, turn signal sound and traction control on one.
- **App:** builds in Xcode and runs on iPhone (iOS 18). Demo mode runs the whole app with no scooter.
- **Safety, from Volt's iOS port** (`JJRicks/volt` `ios/`): the owner key lives in the Keychain and only goes to a
  saved scooter or one you confirm; every change waits for a fresh status and a "stopped" report and is
  confirmed by readback; each model gets only the controls Volt's per-model rules allow.
- **Parity:** `swift test` replays Volt's own parity data (frames, challenge replies, parsing, the stream
  decoder, model IDs, and the UT5 Max / ST3 Pro control rules and value domains): 110 tests.
- **Checked against the official app:** opcodes and per-model speed presets confirmed against NAVEE 2.2.0, and
  the ST3 Pro's firmware speed cap documented, in [docs/navee-app-2.2.0.md](docs/navee-app-2.2.0.md).
- **Not yet:** ride/charge recording. See *Next steps*. (Find My is an Apple FMNA
  feature, not a NAVEE command — the iOS path is Apple's accessory setup, not a sniffable opcode; see
  [docs/navee-app-2.2.0.md](docs/navee-app-2.2.0.md).)

## What's in it

| Module | What it is | Platforms |
| --- | --- | --- |
| `NaveeCore` | Protocol framing, AES-128 login, readings parser, owner-key tools, `Session` state machine, `FakeScooter` simulator | any (pure Swift, no Foundation needed) |
| `NaveeBLE` | CoreBluetooth transport — the only platform-specific code | macOS/iOS (compiles to empty elsewhere) |
| `navee` | Command-line test tool | key tools + simulator anywhere; live Bluetooth on macOS |

92 tests pass on Linux and macOS. The protocol tests use the exact OEM frames and AES vectors from Volt's
own test suite, plus Volt's exported parity cases, so a green run means byte-for-byte compatibility with the
app the scooter already trusts.

## Repo layout

```
NaveeKit/        the Swift package (NaveeCore, NaveeBLE, navee CLI) — the engine
app/             the SwiftUI iOS app (NaveeApp.xcodeproj) that uses NaveeKit
```

## Build and test the package

Needs Swift 5.9+ (Xcode 15+, or the Swift toolchain). From the repo root:

```sh
cd NaveeKit
swift build
swift test
```

On a Mac with only the Command Line Tools selected, `swift test` can't find XCTest. Point it at Xcode:
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer swift test` (or `sudo xcode-select -s
/Applications/Xcode.app` once).

## The iOS app

Open `app/NaveeApp.xcodeproj` in Xcode, pick a simulator or your iPhone, and run (⌘R). It builds and runs on
an iPhone and the simulator (iOS 18; verified on device Dec 2026). The app references the local `NaveeKit` package, so open the
`.xcodeproj` directly — don't open the repo folder or `Package.swift` as a separate window at the same time,
or Xcode reports the package as "already opened from another project or workspace".

**Try it with no hardware:** on the connect screen tap **Try demo mode**. It runs the whole app against the
in-memory simulated scooter (`FakeScooter`), with live-changing battery, speed and charging you can drive
from toggles. What's in the app today:

- **Connect** — paste or generate the owner key (kept in the Keychain, on this iPhone only), or open the
  built-in guide to the four Android-free ways to get it; then scan and pick a scooter by signal strength.
  Scooters you've connected to are saved and reconnect without a scan. The key only goes to a saved scooter
  (matched by the address in its advertisement or its Bluetooth identifier, then by serial after login) or to
  one you confirm, because an unowned scooter adopts the first key it's offered.
- **Home** — a battery ring gauge, lock/unlock, live speed, a charge-time estimate while charging, and links
  onward.
- **Ride** — a speedometer and trip stats (distance, time, average, top speed, odometer).
- **Settings & controls** — the controls each model gets follow Volt's per-model rules (charge limit, top
  speed, traction control, energy recovery, units, range estimate, turn sound, …). A flask marks a control the
  official app sends for this model that nobody has confirmed on one yet; controls the official app hides
  (Volt's experiments) appear only with "Show experimental controls". Every change, Lock included, is sent
  only when the scooter has just reported a fresh status and that it's stopped (and, per control, unlocked or
  its firmware read), one at a time, and is confirmed by reading it back — Volt's MutationGate.
- **All readings** — every value the scooter reports, grouped.
- **Handlebar PIN** — set or clear the scooter's 4-digit unlock PIN (`0x63`, the format the official app uses).
  Guard-railed: typed twice to confirm, a nudge on obvious PINs, sent only while connected and stopped,
  confirmed by the scooter, and never stored or read back. Needed before proximity unlock.
- **Release / unbind** — hand the scooter back so the official app or a new key can own it (`0x50`, the command
  the official app sends on unbind). Guard-railed: type RELEASE to arm, a confirmation dialog, connected and
  stopped only, and on success Cruisr forgets the scooter and disconnects. This is the escape hatch if you
  bound a scooter with Cruisr first and later want the NAVEE app.
- **Find My & PIN guide** — a walkthrough for Apple Find My (the handlebar gesture puts the scooter in pairing
  mode, then Apple's Find My app pairs with it — Cruisr sends nothing) and proximity unlock.
- **Navigate** — turn-by-turn directions with a "miles to empty" range bar and range warnings. The estimate is
  physics-based: weight, speed, hills, wind and a cold battery all count, and it learns from your own rides.
  It warns you, by voice too, if you won't make it and tells you what speed will get you there. See
  [docs/navigation-range.md](docs/navigation-range.md).

Controls and demo behaviour are covered by the package's unit tests, so the logic is verified even though the
scooter hasn't arrived. `ParityTests` also replays Volt's own parity cases (frames, the owner check's
challenge replies, parsing, the stream decoder, advertised model IDs, and the per-model control rules and
value domains for the UT5 MAX and ST3 Pro), so NaveeKit talks to the scooter exactly as Volt's Java does. See
`NaveeKit/Tests/NaveeCoreTests/Parity/NOTICE.txt`.

## The CLI

```sh
swift run navee <command>
```

Works anywhere (no scooter, no Bluetooth):

| Command | What it does |
| --- | --- |
| `newkey` | Make a fresh owner key for an unowned scooter |
| `key-from-id <userID>` | Derive the owner identity from a NAVEE account's numeric user ID |
| `key-from-file <path>` | Read the owner identity out of a setup/backup file |
| `key-from-frame <hex>` | Read it out of a captured `0x30` owner-check frame |
| `simulate <identityHex>` | Full login + readings + lock/unlock against the built-in fake scooter |

Needs macOS and a real scooter:

| Command | What it does |
| --- | --- |
| `scan` | List nearby NAVEE scooters (model ID, advertised address, signal, identifier) |
| `connect <identityHex> [options]` | Connect, authenticate, print live readings |
| `lock <identityHex> [options]` / `unlock …` | Connect and lock/unlock, once the scooter reports it's stopped |

Options: `--address <12 hex>` or `--id <uuid>` (from `scan`) names the scooter that gets the key; without
them the tool goes ahead only if exactly one scooter is in range, after you confirm it. `--serial <serial>`
stops the session unless the scooter's serial matches. With two scooters nearby, always name one: a new or
reset scooter takes the first key it's offered.

The first time you run a Bluetooth command, macOS asks permission under **System Settings → Privacy &
Security → Bluetooth**; allow the terminal (or Xcode) that launched it.

## Getting the owner key WITHOUT Android

Every connection — in Volt, in the official app, here — proves ownership with one `0x30` frame carrying six
identity bytes. Daily use needs no account and no server; the trick is getting those six bytes once. Those
bytes are just your NAVEE account's numeric **user ID** (big-endian, with a `0x88` marker byte), so the
easiest route is to read that number off the NAVEE app's own login with Proxyman.

### Recommended: read your user ID with Proxyman (iPhone only, keeps the NAVEE app working)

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

### Other routes

1. **Make a new owner key (`newkey`).** If a scooter has never been added to the NAVEE app (or you remove it
   there first), it has no owner and adopts the first key it's offered. `newkey` mints one with the same
   shape as a real account identity. It needs nothing but the app, but the NAVEE app can't use the scooter
   until you release it from Cruisr (Release / unbind). Tested on a UT5 MAX.

2. **Sniff the owner check off the air (`key-from-frame`).** The `0x30` frame normally goes out unencrypted.
   With a cheap BLE sniffer (e.g. an nRF52840 dongle running Wireshark, ~$10–30) you capture the official
   **iOS** NAVEE app connecting to your scooter once, find the frame that starts `55 aa 00 30 09`, and paste
   it in.

3. **Borrow an Android phone once.** Install NAVEE, sign in, run the pairscooter.jjricks.com helper, save the
   setup file, and feed it to `key-from-file`.

The key belongs to your NAVEE account, not to one scooter, so every scooter on that account accepts the same
key.

## What's deliberately NOT here

- **No firmware or reset commands.** `Protocol.write` refuses anything outside a tiny allowlist (reads, lock,
  challenge reply), same guardrail as Volt. Two sensitive owner actions — the handlebar PIN (`0x63`) and
  release/unbind (`0x50`) — are reachable only through their own dedicated, gated, confirmed methods, never
  the generic path.
- **No Find My command.** The *Android* app 2.2.0 sends no "enable Find My" BLE command; the FMNA stack lives
  in the dashboard firmware. On iOS, Find My is enabled through Apple's own accessory-setup flow, not a NAVEE
  opcode — a different, iOS-only path still to be worked out. See [docs/navee-app-2.2.0.md](docs/navee-app-2.2.0.md).
- **Proximity unlock and the PIN** are understood (setting `0x61`; PIN `0x63`/`0x7A`) but are kept out of the
  controls: proximity needs the handlebar PIN and a phone bonded with the scooter, and the iOS side of that
  is step 3. Volt's own iOS port leaves them out for the same reason.

## Next steps

- **Step 2 (now):** confirm each control on both scooters with the arrival checklist, one at a time; mark
  each confirmed in `Settings.swift`. Handlebar PIN is in (guarded); confirm it on hardware.
- **Step 3:** proximity-unlock pairing on iOS (the enable command is just `0x61`; the open question is the
  pairing/unlock behavior on a real scooter). Find My on iOS means driving Apple's FMNA accessory setup against
  the scooter's firmware service, not a NAVEE command (see the doc above) — a separate investigation.
- **Step 4:** ride recording (GPS), charge tracking, estimates, encrypted backups.
- **Step 5:** Live Activity for charging, widgets, riding screen.
- **Done early:** turn-by-turn navigation with an energy-aware range check (`EnergyModel`, `RangePlanner`,
  `RoutePath`, `Guidance` in NaveeCore; `Navigate` in the app).

## Attribution

Protocol, readings decoding, owner-key logic and the test vectors are ported from **Volt** by JJRicks
(<https://github.com/JJRicks/volt>), MIT-licensed. This port carries the same license. Volt and this project
are independent community work, not affiliated with or endorsed by NAVEE.
