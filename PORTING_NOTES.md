# Porting notes — Volt → iOS/macOS (NaveeKit)

A note for **JJRicks** and anyone from the Volt project. This repo is an independent iOS/macOS port-in-progress
of Volt's scooter-facing core, written in Swift. It reuses Volt's protocol knowledge under the MIT license and
is not affiliated with NAVEE. This document records what we carried over faithfully, what we changed, what we
had to solve differently because iOS is not Android, and a couple of small things in the Volt source that were
worth flagging.

The target scooters are a **UT5 Max** and an **ST3 Pro**. The UT5 Max has connected through `NaveeBLE` and Lock
is confirmed on it; the ST3 Pro is being set up now. Everything else is validated against a software scooter and
against Volt's own parity data (below).

## Scope of this port (step 1)

Only the parts a first connection needs, re-implemented from scratch in Swift:

- OEM framing (`55 AA … FE FD`, checksum, both checksum styles)
- The owner handshake: `0x30` owner check, AES-128 / XOR challenge, `0x31` reply
- A readings decoder for `0x70/0x72/0x79/0x90/0x91/0x92/0x73/0x74` (battery, ride, core settings, firmware, serial)
- Owner-key generation and extraction
- A transport-agnostic `Session` state machine + a `FakeScooter` simulator

Deliberately **not** ported: the entire UI, ride recording, charge estimation, backups, maintenance,
compatibility reporting, localization. Those come later.

## What was carried over faithfully

These were ported to match Volt byte-for-byte, and the Swift test suite reuses Volt's own fixtures to prove it:

- **The five challenge keys and the AES-128-ECB/XOR response logic** (`Protocol.swift`). The AES tests use the
  same independent vectors as Volt's `ProtocolTest.java`.
- **Frame encode/parse**, including the rule that **reads carry no length byte** but **writes do**, and the
  **two checksum styles** (standard, and the N65i's header-free sum). The stream decoder's reassembly behavior
  matches, including resync on noise and never mixing styles within a connection.
- **The readings offsets and quirks**: sign-magnitude current/temperature (not two's complement), the separate
  `0x79` sign-state correction that must not re-age a sample, same-frame-only V×A power, the v0/v1 ride format
  with the extended unsigned-32 odometer, and "an older or rejected reply never fabricates a zero reading."
- **The owner-identity model** from `docs/validation/new-scooter-setup.md`: six big-endian bytes = the account's
  numeric user ID, `0x88` marker on the top byte, role 0/1, and "an unowned scooter adopts the first owner key
  it's offered."
- **The command allowlist guardrail**: the generic writer refuses anything outside {reads, lock, challenge
  reply}. Release (`0x50`), firmware and reset are not reachable, same as Volt.

## What we did differently (and why)

### 1. Language and structure
Volt is ~119k lines of Java + Android views. This is Swift, split so the scooter logic has zero platform
dependency:
- `NaveeCore` — pure Swift, no Foundation, no Bluetooth. Builds and tests on Linux CI.
- `NaveeBLE` — the only CoreBluetooth file; compiles to empty where CoreBluetooth is absent.
- `navee` — a CLI test harness.

### 2. A transport-agnostic `Session` instead of `BleController`
Volt's `BleController` interleaves the GATT callbacks, the handshake, the mutation gate and the read policy in
one Android class. We split the **pure state machine** (handshake → ready → poll, lock/unlock) out from the
transport behind a 1-method `SessionTransport` protocol. The same `Session` drives real Bluetooth, the
simulator, and SwiftUI previews. This is the biggest structural departure.

### 3. Device identity: iOS hides the MAC address
Volt keys everything off the scooter's Bluetooth MAC and has a "Find at a new address" flow around it. **iOS
never exposes the MAC** — you get a per-install `CBPeripheral.identifier` (UUID) instead. The scooter's
manufacturer data carries its address anyway (marker, model ID, then six address bytes), as Volt's iOS port found.
So a saved scooter (`SavedScooter`, `KeyOfferPolicy`) is recognised before connecting by that **advertised
address**, else by the saved identifier, and only when exactly one saved scooter fits; after the owner check its
**serial** (`0x74`) must match or the session stops before anything is sent. This matters because an unowned
scooter adopts the first key it's offered: the key never goes to an unsaved scooter unless the person picked and
confirmed it, and the CLI won't connect to "the first scooter it sees".

### 4. Advertisement parsing: iOS gives you a dict, not the raw record
Volt walks the raw AD bytes of `ScanRecord.getBytes()` and warns against
`getManufacturerSpecificData()` because it eats the PID low byte. On iOS there is **no raw record at all** —
`CBAdvertisementDataManufacturerDataKey` hands you the type-0xFF structure's bytes, whose first two bytes
CoreBluetooth calls the company ID. NAVEE puts the marker and model ID there, so `AdvertisementParser
.fromManufacturerData` reads `marker = m[0]`, `pid = m[1] | m[2] << 8`, `address = m[3...8]`, matching the
official app (checked against Volt's `models-v1.json`). The raw-record path is kept for tests. The advertised
name isn't a stable key (a UT5 MAX switched between its custom name and plain "NAVEE"), so scans also list a
scooter by its model ID and address.

### 5. Write type
Volt prefers `WRITE_TYPE_NO_RESPONSE` when available. We prefer **write-with-response** when the characteristic
supports `.write`, because on CoreBluetooth that avoids the `canSendWriteWithoutResponse` back-pressure dance
and, usefully, lets iOS fragment writes larger than the ATT MTU. The 24-byte AES challenge reply exceeds the
default 20-byte usable MTU; with-response makes that a non-issue regardless of MTU negotiation.

### 6. The owner-ID story on iOS — no logcat, so a different capture path
This is the part that changes most on iPhone, so it's worth spelling out.

**Why Volt's capture helpers don't port.** All three (Chrome/USB, Shizuku, ADB) work by flipping on the NAVEE
app's own debug logging and reading the `Send authData:` line out of **logcat**. iOS has no logcat and no way for
one app to read another's logs or sandbox — so the entire capture mechanism is Android-only, not just the
tooling around it. There's also no equivalent of reading the key back from the scooter: the `0x30` exchange only
accepts or rejects an offered identity and **no command carries the stored identity back**, so "just read it off
the scooter over BLE" is impossible on any platform.

**What's left, and how friendly each is.** Since the identity is only data — the account's numeric user ID — we
lean on that. `OwnerKey.swift` implements four routes; the UI now orders them by how painless they are on an
iPhone:

1. **Make a new key** (`OwnerKey.generate()`) — for a scooter not yet bound in the NAVEE app (or released from
   it first). One tap, no account, no capture. This is the recommended path for a new scooter and needs nothing
   external. Trade-off is the usual one: while the scooter holds our key the official app can't also own it
   until released.
2. **Derive from the account user ID** (`OwnerKey.fromUserID()`) — the route that lets **both apps coexist**,
   because reconstructing the key from the same user ID yields the identical six bytes the official app uses. The
   friendly iOS way to *read* that number without Android: run **Proxyman** (free, App Store — captures your own
   traffic through an on-device VPN, no computer, no jailbreak), sign out/in of NAVEE, and read the **`userId`**
   field from the login response to **`lj.naveetech.com`** (a number ≤10 digits). The app now has a decimal
   account-ID field that converts this live, so the user never hand-packs hex. (Host/field are
   community-documented and may vary by app version/region; the app validates by connecting, so a wrong number
   simply won't take.)
3. **Sniff the `0x30` owner-check** (`OwnerKeyExtraction.fromAuthFrame()`) — for someone who'd rather not touch
   their login. The frame is unencrypted; capture the official iOS app connecting once with a cheap BLE sniffer
   (e.g. nRF52840 + Wireshark) and read the six identity bytes. No Android, no account credentials.
4. **One-time borrowed Android phone** (`OwnerKeyExtraction.parse()` of a setup file) — last resort, and the only
   route that actually needs Android, exactly once.

The iPhone-specific contribution over Volt is therefore (a) surfacing the **decimal user-ID entry** in the UI
and (b) documenting the **Proxyman login-capture** route as the stand-in for the missing logcat path. Full
user-facing write-up in [`docs/owner-key-ios.md`](docs/owner-key-ios.md).

**Possible upstream interest:** the `lj.naveetech.com` → `userId` login finding is platform-independent and would
give Volt a credential-light capture option on Android too (read the login response instead of logcat), if that's
ever of interest.

### 7. Changes go through a gate, as in Volt's MutationGate
`Session.change(_:to:)` sends a change only when there's a status reply under 7 s old and a motion report under
6 s old showing 0 km/h, plus, per control and model, "unlocked" or "firmware read" (Volt's CapabilityResolver
preconditions). One change at a time; it's confirmed by reading the setting back (4 s timeout). Lock goes
through the same gate. Status polling also follows the scooter's replies, because iOS suspends timers in the
background and wakes the app only when the scooter sends something; a dropped link is reopened with a pending
connect that never times out.

### 8. Per-model controls and parity with Volt
Which controls a model gets, how confirmed each is, and its preconditions follow Volt's per-model rules, checked
by `ParityTests` against Volt's exported `controls-v1.json` (trimmed by `tools/parity/trim-controls.py`), with
`frames-v1.json` and `models-v1.json` replayed as-is. For the ST3 Pro this removed charge limit (the official
app hides it), added acceleration and the 25–45 km/h top speeds, and dropped "actual riding" from the range
estimate. Two deliberate differences, both experimental and allowed by name in the tests: the drive-mode cap
goes to 32 km/h (Volt stops at 20), and it's offered on the ST3 Pro using the UT5 MAX's command, where Volt has
no mapping.

On the ST3 Pro the status reply's byte 1 is the Eco/Turbo acceleration setting (3/5), not the drive mode
(Volt's `settingsByteIsAcceleration`), so it's read back as acceleration there and the drive mode comes only
from the home report. A change whose readback field the scooter has never reported (acceleration on the UT5 MAX,
the drive-mode cap on an ST3 Pro, whose status reply ends before byte 42) finishes as acknowledged, and the app
shows the value it sent. "Stay on while locked" (`lock_expiry`, 0x6F sub 2, byte 34) follows Volt, and backs the
opt-in "keep the scooter on while charging" (Volt's `KeepOnCharging`, simplified).

## Notes / questions for the Volt developer

These would help the port and might be useful upstream:

1. **Find My.** Volt intentionally leaves it out (`FEATURES.txt`: "Find My/Find Hub networks remain outside
   this offline app"). The ST3 Pro and others ship with Apple Find My, and the owner wants the enable toggle.
   NAVEE's support docs describe it as a "Laboratory Features → Enable Find My" setting plus a handlebar
   gesture. **Do you happen to know the command/opcode the official app sends to enable it?** We'll otherwise
   have to sniff it. (We would not touch the Find My network itself — only the one enable setting.)

2. **Proximity unlock on iOS.** We understand the setting (`0x61`, and the pairing/PIN gating in
   `ProximityFollowUp`). The open question is iOS-specific: Volt triggers Android bonding directly, which iOS
   doesn't allow. Do you know whether the proximity feature relies on a standard BLE bond, or something the
   scooter initiates? That determines whether it's reproducible on iOS.

3. **Minor source observations** (nothing wrong, just flagging):
   - `Telemetry.java` decodes `charge_cycles` as **LE16** but most adjacent battery counters are BE; it's
     clearly intentional per the OEM, just an easy thing to misread when porting. Called out here so the next
     porter doesn't "fix" it.
   - The `drivingModeLabel` per-model maps (UT5 MAX 2538, GT5 Max 25462, ST3 Pro 23452) were the single most
     useful thing to have — thank you for keeping them model-scoped with the "never infer the mode-change
     command from these" warning. We preserved that warning verbatim in spirit.

## Status (Dec 2 2026)

- `NaveeCore` + the simulator: **working, 92 tests green** (Linux and macOS), including Volt's parity data.
- `NaveeBLE` (CoreBluetooth): **connected to a UT5 Max**; Lock confirmed on hardware. ST3 Pro next.
- NaveeApp runs on iPhone. Owner key in the Keychain; saved scooters reconnect without a scan.
- Two real protocol subtleties were caught during the port by testing against the simulator: reads having no
  length byte, and the outbound challenge reply having no status byte. Both are handled and regression-tested.

## License / attribution

MIT, same as Volt. Protocol framing, crypto, readings offsets, the owner-key model and the test vectors are
ported from **Volt** (https://github.com/JJRicks/volt). Independent community project; not affiliated with,
endorsed by, or supported by NAVEE.
