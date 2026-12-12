# Developing Cruisr and NaveeKit

Notes for building, testing and extending the app and its Swift package. For what Cruisr does and how to use
it, see the [README](../README.md).

## What's in it

| Module | What it is | Platforms |
| --- | --- | --- |
| `NaveeCore` | Protocol framing, AES-128 login, readings parser, owner-key tools, `Session` state machine, `FakeScooter` simulator | any (pure Swift, no Foundation needed) |
| `NaveeBLE` | CoreBluetooth transport — the only platform-specific code | macOS/iOS (compiles to empty elsewhere) |
| `navee` | Command-line test tool | key tools + simulator anywhere; live Bluetooth on macOS |

180 tests pass on Linux and macOS. The protocol tests use the exact OEM frames and AES vectors from Volt's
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

## The iOS app in Xcode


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
- **Ride** — a speedometer and trip stats over a live map, with Record / pause / finish.
- **Rides** — recorded rides with a speed-coloured route map, stats, charts, splits and GPX export
  (`RideRecording.swift` in NaveeCore; `RideRecorder`, `RideDetailView`, `RidesListView` in the app).
- **Settings & controls** — the controls each model gets follow Volt's per-model rules (charge limit, top
  speed, traction control, energy recovery, units, range estimate, turn sound, …). A flask marks a control the
  official app sends for this model that nobody has confirmed on one yet; controls the official app hides
  (Volt's experiments) appear only with "Show experimental controls". Every change, Lock included, is sent
  only when the scooter has just reported a fresh status and that it's stopped (and, per control, unlocked or
  its firmware read), one at a time, and is confirmed by reading it back — Volt's MutationGate.
- **All readings** — every value the scooter reports, grouped.
- **Handlebar PIN** — set or clear the scooter's 4-digit unlock PIN (`0x63`, the format the official app uses).
  Guard-railed: typed twice to confirm, a nudge on obvious PINs, sent only while connected and stopped,
  confirmed by the scooter. The PIN can be shown on request (read with `0x7A`) but is never stored.
  Needed before proximity unlock.
- **Release / unbind** — hand the scooter back so the official app or a new key can own it (`0x50`, the command
  the official app sends on unbind). Guard-railed: type RELEASE to arm, a confirmation dialog, connected and
  stopped only, and on success Cruisr forgets the scooter and disconnects. This is the escape hatch if you
  bound a scooter with Cruisr first and later want the NAVEE app.
- **Find My & PIN guide** — a walkthrough for Apple Find My (the handlebar gesture puts the scooter in pairing
  mode, then Apple's Find My app pairs with it — Cruisr sends nothing) and proximity unlock.
- **Navigate** — turn-by-turn directions with a "miles to empty" range bar and range warnings. The estimate is
  physics-based: weight, speed, hills, wind and a cold battery all count, and it learns from your own rides.
  It warns you, by voice too, if you won't make it and tells you what speed will get you there. See
  [docs/navigation-range.md](navigation-range.md).

Controls and demo behaviour are covered by the package's unit tests. `ParityTests` also replays Volt's own parity cases (frames, the owner check's
challenge replies, parsing, the stream decoder, advertised model IDs, and the per-model control rules and
value domains for every model in ModelCatalog), so NaveeKit talks to the scooter exactly as Volt's Java does.
The UT5 MAX and ST3 Pro have hand-checked rules in `Settings.swift`; every other model's rules are generated
from Volt's export into `VoltModelRules.swift` by `tools/parity/gen-volt-rules.py`. See
`NaveeKit/Tests/NaveeCoreTests/Parity/NOTICE.txt`.

## Staying connected in the background (Bluetooth state restoration)

Cruisr keeps its scooter link while it's in the background (the `bluetooth-central` mode). iOS may still end a
suspended app to free memory. So the app's one `CBCentralManager` carries a restore identifier
(`ScooterBLE.appRestoreIdentifier`), which makes iOS keep the pending connect and the notify subscription. iOS then
relaunches Cruisr in the background, with no window, when the scooter next sends something.

- `NaveeAppApp.init` (before any scene) attaches the ride and charge recorders and calls
  `ScooterViewModel.resumeHeldLink()`. That recreates the central with the same identifier and reconnects the scooter
  Cruisr was holding (`heldScooterSerial` in UserDefaults; set once a connection is ready, cleared by Disconnect,
  Cancel, a failed owner check, or a link that ends for good).
- `ScooterBLE.willRestoreState` keeps the peripherals iOS hands back. `connect(savedPeripheralID:)` reuses them and
  picks up an already-connected link where it is. The owner check always runs again.
- The same resume runs on an ordinary launch, as a quiet pending connect (no fallback scan, no "switched on?" prompt).
- iOS doesn't relaunch after a force quit from the app switcher, after Bluetooth is turned off, or before the first
  unlock after a restart. The next normal launch resumes the link.
- Testing: connect, background the app, and end it the way iOS would, not by swiping it away (that's a force quit,
  which iOS doesn't relaunch from). A reliable way is a temporary debug-only `kill(getpid(), SIGKILL)` while
  backgrounded. Then make the scooter send something (lock or unlock it at the handlebar, or ride it), and check
  the device console for Cruisr's background launch.

## iCloud sync (CloudKit)

`app/NaveeApp/CloudSync.swift` syncs rides, charges, maintenance reminders and the saved-scooter list through
the private CloudKit database with `CKSyncEngine`, one record per item (`NaveeCore/CloudItem.swift` names
them), all in the zone `Cruisr` of container `iCloud.com.mjcocat.naveeios`. Rides and charges are a JSON file
asset (`file`); reminders and scooters are JSON bytes (`json`). A conflict takes the server's copy. Keys never
go to CloudKit: with sync on, `KeyKeychain` (ScooterStore.swift) stores the owner key and shared keys as
synchronizable iCloud Keychain items, end-to-end encrypted. Turning sync off writes a device-only copy and never
deletes the synced one (deleting a synced item deletes it on every device); reads prefer the device-only copy. Sync is off until the person turns it on in App settings, and nothing touches CloudKit
before that, so a missing container can't crash the app.

**One-time setup** (needs the Apple developer account, so it's done in Xcode, not here):

1. Open the project, select the **NaveeApp** target → **Signing & Capabilities**. The entitlements file already
   lists iCloud (CloudKit) and Push Notifications; if Xcode shows a signing error for either, click
   **+ Capability** and add **iCloud** (tick **CloudKit**) and **Push Notifications**.
2. Under iCloud → Containers, add or tick **iCloud.com.mjcocat.naveeios** (the + button creates it).
3. Run on a phone, turn on **Sync with iCloud**, and record or rename a ride. That creates the record types
   (`Ride`, `Charge`, `Reminder`, `Scooter`) in the **Development** environment.
4. Before a TestFlight or App Store build: in the CloudKit Console (icloud.developer.apple.com) open the
   container → **Deploy Schema Changes…** to Production. TestFlight builds use Production and can't create
   record types there.

To test: two devices on the same Apple ID, sync on for both. A ride saved on one shows up on the other after
the push arrives, or when Cruisr comes to the foreground, or after **Sync now**.

### Who's connected (CloudKit public database)

`PresenceService` lets family phones see which phone a shared scooter is on. Each phone saves one
`CruisrPresence` record per shared scooter in the container's **public** database: `tag` (SHA-256 of the
scooter's serial and owner key) and `box` (the `PresenceNote` sealed with AES-GCM under a key derived from the same
two values). Phones find each other's records with a query on `tag`, so the record type needs an index:

1. Run a build with a shared scooter (or after tapping **Share with family**) and connect to it. That creates
   `CruisrPresence` with fields `tag` (String) and `box` (Bytes) in **Development**.
2. CloudKit Console → the container → **Development** → Schema → Indexes → `CruisrPresence` → add
   **Queryable** on `tag`. (If queries fail with "recordName is not marked queryable", add Queryable on
   `recordName` too.)
3. **Deploy Schema Changes…** to Production before a TestFlight build, as above.

Leave the public database's default security roles: anyone signed in to iCloud may create records, only the
creator may change them, which is why each phone writes its own record.

## Hardware status (Dec 2026)

- **UT5 Max:** connects, logs in, reads live readings, and **Lock is confirmed on hardware**. The other
  controls send Volt's commands; Volt has confirmed most of them on a UT5 Max, we haven't yet. Hill assist, the
  strip and star lights and low battery mode were checked against our own capture of the official app (see
  [navee-app-2.2.0.md](navee-app-2.2.0.md)).
- **ST3 Pro:** connects, logs in and reads live on our own scooter. Its settings read back correctly against the
  official app, and its ambient light (`0x5E`) comes from our own capture of the official app. Volt owners have
  confirmed display units, range estimate, turn signal sound and traction control on one.
- **App:** builds in Xcode and runs on iPhone (iOS 18). Demo mode runs the whole app with no scooter.
- **Safety, from Volt's iOS port** (`JJRicks/volt` `ios/`): the owner key lives in the Keychain and only goes to a
  saved scooter or one you confirm; every change waits for a fresh status and a "stopped" report and is
  confirmed by readback; each model gets only the controls Volt's per-model rules allow.
- **Parity:** `swift test` replays Volt's own parity data (frames, challenge replies, parsing, the stream
  decoder, model IDs, and the UT5 Max / ST3 Pro control rules and value domains): part of the 180-test suite.
- **Checked against the official app:** opcodes and per-model speed presets confirmed against NAVEE 2.2.0, and
  the ST3 Pro's firmware speed cap documented, in [docs/navee-app-2.2.0.md](navee-app-2.2.0.md).
- **Not yet:** charge recording. (Find My is an Apple FMNA feature, not a NAVEE command — the iOS path is
  Apple's accessory setup, not a sniffable opcode; see [navee-app-2.2.0.md](navee-app-2.2.0.md).)

## What's deliberately NOT here

- **No firmware or reset commands.** `Protocol.write` refuses anything outside a tiny allowlist (reads, lock,
  challenge reply), same guardrail as Volt. Two sensitive owner actions — the handlebar PIN (`0x63`) and
  release/unbind (`0x50`) — are reachable only through their own dedicated, gated, confirmed methods, never
  the generic path.
- **No Find My command.** The *Android* app 2.2.0 sends no "enable Find My" BLE command; the FMNA stack lives
  in the dashboard firmware. On iOS, Find My is enabled through Apple's own accessory-setup flow, not a NAVEE
  opcode — a different, iOS-only path still to be worked out. See [docs/navee-app-2.2.0.md](navee-app-2.2.0.md).
- **Proximity unlock and the PIN** go through gated paths: proximity (`0x61`) is only sent once the scooter
  reports a handlebar PIN turned on, and the PIN (`0x63`, read with `0x7A`) has its own guarded screen. The
  PIN is shown only when the owner asks and is never stored.

## Protocol notes

- [owner-key-ios.md](owner-key-ios.md) — every way to get the owner key on iOS.
- [navee-app-2.2.0.md](navee-app-2.2.0.md) — what the official app sends, the ST3 Pro's ambient light capture,
  speed presets and firmware caps.
- [navigation-range.md](navigation-range.md) — how the range estimate works.
- `NaveeKit/Tests/NaveeCoreTests/Parity/NOTICE.txt` — Volt's parity data the tests replay.
