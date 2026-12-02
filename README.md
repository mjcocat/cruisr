# NaveeKit — step 1

A Swift foundation for an iOS/macOS app that talks to NAVEE scooters (UT5 Max, ST3 Pro) over Bluetooth,
ported from the Android app **Volt** (JJRicks/volt, MIT). This is step 1 of the plan: the portable core, a
built-in simulator, and a macOS command-line tool to prove it works against the real scooters before any
iOS UI exists.

**Nothing here has touched a real scooter yet.** Every test runs against a software scooter (`FakeScooter`)
that speaks the same wire protocol. The point of the `navee` CLI is to confirm the protocol on your Mac the
moment the scooters arrive.

## What's in it

| Module | What it is | Platforms |
| --- | --- | --- |
| `NaveeCore` | Protocol framing, AES-128 login, readings parser, owner-key tools, `Session` state machine, `FakeScooter` simulator | any (pure Swift, no Foundation needed) |
| `NaveeBLE` | CoreBluetooth transport — the only platform-specific code | macOS/iOS (compiles to empty elsewhere) |
| `navee` | Command-line test tool | key tools + simulator anywhere; live Bluetooth on macOS |

64 tests pass on Linux and will pass identically on your Mac. The protocol tests use the exact OEM frames
and independent AES vectors from Volt's own test suite, so a green run means byte-for-byte compatibility
with the app the scooter already trusts.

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

## The iOS app

Open `app/NaveeApp.xcodeproj` in Xcode, pick an iPhone simulator, and run (⌘R). It builds and runs on the
iOS 16+ simulator (verified Dec 2026). The app references the local `NaveeKit` package, so open the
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
identity bytes. Daily use needs no account and no server; the trick is getting those six bytes once. The
official Android capture reads them out of the NAVEE app's logs, which an iPhone can't do. Four routes avoid
Android, in rough order of ease:

1. **Make a new owner key (`newkey`).** If a scooter has never been added to the NAVEE app (or you remove it
   there first), it has no owner and adopts the first key it's offered. `newkey` mints one with the same
   shape as a real account identity. This is the cleanest route and needs nothing but the app — but it was
   only ever tested on a UT5 MAX, and once set this way the scooter must be *released* before the NAVEE app
   can take it back. Good for a brand-new scooter you don't plan to use the official app with.

2. **Derive it from your account's user ID (`key-from-id`).** The six bytes are just your NAVEE account's
   numeric user ID, big-endian, with a `0x88` top-byte marker. If you can find that number (some apps show it
   in an account/debug screen, or it may appear in a NAVEE account data export), this reconstructs the
   identity directly. Unconfirmed until we try it on your account.

3. **Sniff the owner check off the air (`key-from-frame`).** The `0x30` frame normally goes out unencrypted.
   With a cheap BLE sniffer (e.g. an nRF52840 dongle running Wireshark, ~$10–30) you capture the official
   **iOS** NAVEE app connecting to your scooter once, find the frame that starts `55 aa 00 30 09`, and paste
   it in. No Android involved at all. This is the most general route; it just needs the sniffer.

4. **Borrow an Android phone once.** Install NAVEE, sign in, run the pairscooter.jjricks.com helper, save the
   setup file, and feed it to `key-from-file`. One-time, then never again.

Because both your scooters are (per the code comments) likely on the same NAVEE account, routes 2–4 should
yield one identity that works for both. The ST3 Pro is owner-tested in Volt for readings, units, range
estimate, turn sound and traction control; the UT5 Max is the fully verified reference model.

## What's deliberately NOT here

- **No release/unbind, no firmware, no reset commands.** `Protocol.write` refuses anything outside a tiny
  allowlist (reads, lock, challenge reply), same guardrail as Volt.
- **No Find My command.** Volt leaves it out on purpose; we'll need to find that single setting ourselves
  (sniffer or NAVEE source) before wiring it in.
- **Proximity unlock** is understood (setting `0x61`) but needs the iOS pairing behavior worked out on a
  real scooter — that's step 3.

## Next steps

- **Step 2:** lock/unlock + live readings + every setting for your two models, behind a small SwiftUI app.
- **Step 3:** proximity-unlock pairing on iOS; find and add the Find My enable command.
- **Step 4:** ride recording (GPS), charge tracking, estimates, encrypted backups.
- **Step 5:** Live Activity for charging, widgets, riding screen.
- **Done early:** turn-by-turn navigation with an energy-aware range check (`EnergyModel`, `RangePlanner`,
  `RoutePath`, `Guidance` in NaveeCore; `Navigate` in the app).

## Attribution

Protocol, readings decoding, owner-key logic and the test vectors are ported from **Volt** by JJRicks
(<https://github.com/JJRicks/volt>), MIT-licensed. This port carries the same license. Volt and this project
are independent community work, not affiliated with or endorsed by NAVEE.
