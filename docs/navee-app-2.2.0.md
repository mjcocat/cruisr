# What the official NAVEE app 2.2.0 shows us

Notes from reading the official NAVEE Android app (`com.navee.ucaret`, version 2.2.0, build 115) and from
**pepperonas/navee-st3-pro**, an independent hardware teardown of an ST3 Pro. Both are reference material only:
no app code is copied here, and nothing below adds a command that releases, re-flashes or unbinds a scooter.

Our two scooters: **UT5 Max** (PID 2538 / model 25382) and **ST3 Pro** (PID 2345 / model 23452).

## The headline: the ST3 Pro's speed cap is firmware-enforced and can't be raised over the air

pepperonas spent weeks on exactly the goal of raising the ST3 Pro's top speed by software, with hardware
instrumentation, and concluded it is **not possible** on this firmware:

- The cap lives in the **motor controller** (LKS32MC081), set by a region byte (`0xCF` = 22 km/h on a DE unit,
  `0xB7` = 30 km/h on a Global unit).
- Both speed commands — `0x6E` (set speed/mode) and `0x6B` (custom limit) — are **acknowledged and then
  ignored** by the controller when the value is above its region cap. They verified this on the air and by
  splicing the internal UART wire.
- The official app's own manual-slider fork (their build) sends the same `0x6E` and is capped the same way.
- Over-the-air firmware replacement is blocked (a second OTA validator rejects any modified image; the
  controller has no UART bootloader, only SWD). Raising the cap would need physical access to the controller.

What this means for NaveeApp: **top speed and the speed limits can only lower the scooter within its region
cap, never raise it past it.** On a DE unit that ceiling is ~22 km/h whatever value we send. The owner's ST3
Pro is a US unit, so its firmware ceiling is higher, but the same rule holds — the controller, not the app,
has the last word. We present these as "set within the firmware's limit," and the change gate's readback will
show when a value didn't take.

## Opcodes confirmed against the 2.2.0 app

These match what NaveeKit already sends (good news — our Volt-derived wire forms are right):

| Setting | Opcode | Wire | Source in the app |
| --- | --- | --- | --- |
| Lock | `0x51` | `[0/1]` | — |
| Cruise control | `0x52` | `[0/1]` | — |
| Energy recovery | `0x53` | `[v]` | `EnergyRecoveryPopup` |
| Custom speed limit | `0x6B` | `int`, `v\|0x80` = on, `0` = off | `SpeedLimitActivity` |
| **Top speed** | `0x6E` | sub `[1, kmh]` | `MaxSpeedActivity` |
| **Dual-drive toggle** | `0x6E` | sub `[2, 0/1]` | `DeviceMoreActionActivity` |
| **Drive-mode (D) cap** | `0x6E` | sub `[3, (kmh & 0x7F) \| (on ? 0x80 : 0)]` | `MultiSpeedLimitActivity` |
| Turn signal sound | `0x60` | `[0/1]` | — |
| Proximity unlock | `0x61` | `[0/1]` | `DeviceLockSettingActivity` → `k(97, 0/1)` |
| Read status / FW / SN | `0x70` / `0x73` / `0x74` | — | — |

## Per-model facts worth having

- **Top speed presets** come from the model's PID, not the region:
  - UT5 Max (2538): **25 / 32 / 40 / 50**.
  - ST3 Pro (2345): **25 / 30 / 35 / 40**. (NaveeKit updated from the 25/32/40/45 in Volt's older export.)
  - A DE unit whose cloud `latlngCountryValue == 1` rewrites a requested **20 → 22**.
- **The per-mode (Drive) speed cap is NOT an ST3 Pro feature in the official app.** The `MultiSpeedLimitActivity`
  screen — the one that sets a separate Drive-mode limit (`0x6E` sub 3, `limitSpeedD`) and a Sport limit — is
  shown only for PIDs **2808 / 2809 / 2810 / 2811 / 2831**, a newer family, not the ST3 Pro or the UT5 Max.
  - Its Drive-mode range is 5–15 km/h (DE/IT/SE) or 5–20 (US).
  - So our `drive_speed_limit` control on the ST3 Pro sends a command the official app never sends to that
    model. We keep it **experimental**, and given the firmware-cap finding above it will most likely be
    acknowledged and ignored. Worth one test with the scooter stopped, then leave it off.
- **Region** (`areaCode`) is derived by the app from the serial number's characters 8–10 — it is **not** read
  live from the scooter over BLE. The scooter only receives a region byte once, at bind time (`0x6F` sub 8),
  from the cloud bind response. We don't send that.

## Find My: there is no app command to grab

One of the things we hoped to find was the opcode the official app sends to enable Apple Find My. **It doesn't
send one.** The entire Find My (FMNA) stack — key exchange, crypto, pairing — lives in the **dashboard
firmware** and talks to Apple's network directly (pepperonas found 33 `fmna_*` symbols in the dashboard
binary; the app has none). The app has no "enable Find My" BLE command at all.

Consequence: our roadmap item "sniff the app to find the Find My enable command" is a dead end — there is
nothing in the app to sniff. If Find My is to be toggled from NaveeApp at all, it would have to come from the
scooter firmware's own BLE surface (not yet mapped) or be left to the official app, which is what Volt chose.

## Proximity unlock: simpler than feared, but still needs testing

The app's proximity toggle just sends `0x61` with `1` (our exact wire form), after a confirmation popup that
reminds the owner a handlebar PIN must be set. There's **no `createBond` call in that flow** — the app doesn't
force an Android Bluetooth bond to turn it on. That's encouraging for iOS, where app-initiated bonding isn't
allowed: enabling the setting may be reproducible. Whether the *unlock* then works depends on pairing behavior
we still can't see without a real scooter. Proximity unlock stays out of NaveeApp's controls until that's
tested on hardware.

## Other endpoints and account notes

- The user ID that becomes the owner key comes from the **login response** at `https://lj.naveetech.com/...`
  (field `userId`), which is the Proxyman route in the arrival checklist.
- The cloud API uses a session cookie, no request signing.
