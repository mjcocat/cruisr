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
  - Tested on the owner's ST3 Pro (Dec 2026): the drive-mode cap was acknowledged and ignored, and the custom limit
    (`0x6B`) cleared as soon as the throttle was released (and was exceeded under acceleration while the readback
    still showed it set). Cruisr dropped both and keeps **Top speed** (`0x6E` sub 1) as its only speed control.
- **Region** (`areaCode`) is derived by the app from the serial number's characters 8–10 — it is **not** read
  live from the scooter over BLE. The scooter only receives a region byte once, at bind time (`0x6F` sub 8),
  from the cloud bind response. We don't send that.

## Find My: no proprietary command in the *Android* app — but iOS is a different mechanism

The **Android** app sends no "enable Find My" NAVEE command, and the FMNA (Find My Network Accessory) stack —
key exchange, crypto, pairing — lives in the **dashboard firmware** (pepperonas found 33 `fmna_*` symbols in
the dashboard binary; the Android app has none).

But that's the Android app, and Find My is an Apple protocol Android can't speak, so its absence there tells us
little about the iPhone. On iOS, enabling a Find My accessory doesn't go through a vendor's proprietary BLE
command at all — it goes through **Apple's FMNA accessory-setup flow**: the system (via the Find My app, or a
vendor app that calls Apple's accessory-setup APIs) pairs with the firmware's standard FMNA GATT service and
exchanges keys. The scooter already implements that service (that's what the firmware symbols are). So the
realistic iOS path is **not** "sniff a NAVEE opcode" but "drive Apple's FMNA accessory setup against the
scooter's FMNA service" — something only an iOS app can do.

What this changes:
- Scrap "find the NAVEE Find My opcode by sniffing" — there probably isn't one, on either platform.
- The open iOS questions are instead: does the firmware advertise the FMNA pairing service in a mode we can
  reach, and can a third-party app invoke Apple's accessory setup, or does it require the official app's Apple
  "network accessory" entitlement? Confirming this needs the **iPhone** NAVEE app (encrypted on the App Store,
  so it needs a jailbroken device or a decrypted IPA to read) or a BLE scan of the scooter for Apple's FMNA
  service UUID once it's in range.
- Until then, Find My stays enabled through the official app, as Volt does. This is a firmware+Apple feature,
  not a NAVEE-command feature.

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

## ST3 Pro ambient light (captured from the iOS app, Dec 2026)

Not in Volt. From a PacketLogger capture of the official iOS app on Mike's ST3 Pro:

- Write `0x5E [code]`. `0` turns the light off; `1…15` turns it on with a style.
- Read back at `0x70` payload byte 10: bit 4 (`0x10`) = on, low nibble = style (kept while off).
- Codes are color-major, `code = color × 3 + slot + 1` (colors red, green, blue, purple, rainbow; slots
  Always On, Breathing, Flowing). The app offers Always On in the four solid colors, Breathing and Flowing in
  those plus rainbow, and Marquee in rainbow only — Marquee is code 13 (the unused rainbow/Always On slot).
- The app warns that the headlight must be on for the ambient light to show. The ST3 Pro has no app headlight
  toggle; `0x54` is the tail light ("Tail Light On") and `0x57` is "Auto-Sensing Headlight".

The same status reply showed byte 13 bit 0 = 1 (proximity unlock on) and byte 19 = 3 (start speed 3 km/h), matching the app (proximity on; start speed 1.8 mph, the default). The
app labels start speed 0, 0.6, 1.2, 1.8, 2.4, 3 mph for 0–5 km/h.

## UT5 MAX hill assist, strip and star lights, low battery mode (captured from the iOS app, Dec 2026)

From a PacketLogger capture of the official iOS app on Mike's UT5 MAX. Every frame matches Volt's
`ScooterCommands` byte for byte (Volt verified all of these on a UT5 MAX), and so do the readback offsets and masks.
Offsets below are payload bytes after the status byte, as in `Readings.swift`.

| Control | Write | Readback (`0x70`) |
|---|---|---|
| Walk assist (Volt `hill_start_assist`) | `0x81 [1, 0/1]` | byte 37 bit 0 |
| Power assist (Volt `parking_assist`) | `0x81 [2, 0/1]` | byte 37 bit 1 |
| Hill descent control | `0x81 [3, 0/1]` | byte 37 bit 2 |
| Low battery mode (Volt `low_power`) | `0x6F [5, 0/1]` | byte 32 |
| Strip light on/off (Volt `line_light`) | `0x6D [4, 0, 0/1]` | byte 10 bit 7 |
| Strip light mode | `0x6D [4, 1, m]` | byte 10 low bits |
| Strip light color, standard / Boost | `0x6D [4, 2, c]` / `0x6D [4, 3, c]` | byte 16 low / high nibble |
| Star light (Volt `star_*`) | `0x6D [5, …]`, same slots | bytes 17 and 18, same layout |

- Modes: 0 Always On, 1 Sync with Headlight, 2 Breathing. Colors on the UT5 MAX: 0 ice blue (the app's teal dot),
  1 red. The light keeps its mode while off.
- The app's Hill Assist screen holds the three assists; "Enabled" on More Features means at least one is on.
  Low battery mode: below 20 % the scooter caps its top speed to stretch the range.
- Byte 10 is also the ST3 Pro's ambient light, in a different layout (bit 4 on, low nibble style), so Cruisr keeps
  the byte raw and reads it per control.
- The capture also showed the app setting the scooter's clock (`0x6F [6, …]`) on connect.

## Every model against Volt (audit, Dec 2026)

Cruisr offers every control Volt's export (registry 20) has a known encoding for, on the models Volt gives it to,
with Volt's evidence and gates (`tools/parity/gen-volt-rules.py`). Before this audit the generator only covered
controls Cruisr already had, which is how the UT5 MAX's assists and lights were missed. Added for other models:
overspeed control (`0x82`, byte 39; also the ST3 Pro, where the official app offers it), long range mode
(`0x6F` sub 7, byte 38), dual motor (`0x6E` sub 2, byte 26), prompt sound (`0x6C`, byte 21), the XT5's ambient,
logo and daytime lights (`0x6D [1|2|3, off/on/follow]`, bytes 10, 23, 24), and scheduled charging (same frames
as the UT5 MAX, whole-hour start times off it). The handlebar PIN screen is shown only on models whose PIN
command Volt knows (`VoltModelRules.pinModels`).

Deliberately not offered:
- The overall and drive-mode speed caps (dropped; see above).
- On the owner's two scooters, Volt's lab-only experiments the official app hides: dual motor, long range mode,
  overspeed control and prompt sound on the single-motor UT5 MAX; the hill assists on the ST3 Pro.
- Prompt sound on the ST3 Pro (refused, below).
- Dual motor on the UT5 Ultra: Volt maps it only on the UT5 Ultra X.

## ST3 Pro: no prompt-sound or volume control

The scooter beeps on every settings change, and nothing in the protocol mutes it. Volt's lab-only prompt sound
(`0x6C`, Sound 1–5) was tried on our ST3 Pro (Dec 2026) and refused with status 255, so it isn't offered.

## UT5 MAX acceleration (Eco/Turbo): experimental only

The ST3 Pro's Eco/Turbo acceleration (`0x58 [3|5]`) is an official setting (PID 2345, read back at `0x70` byte 1).
The official app doesn't offer it on the UT5 MAX. Volt sends the same frame to the UT5 MAX as a lab-only control,
and Cruisr follows: on the UT5 MAX it appears only with **Experimental** on. The UT5 MAX doesn't report the value
back, so a change is acknowledged but never confirmed by readback. Untested on the owner's UT5 MAX (Dec 2026).

## No power-off command

There is no known BLE command to switch a NAVEE scooter off (checked Dec 2026). The official app's command set
(this document, and pepperonas's decompile in `reverse-engineering/navee-apk-decompiled`) has none, and neither does
Volt's (Android or iPhone). `0x59` ("restore vehicle") and `0x50` (release) are the only nearby opcodes, and Cruisr
must never send either for this. Lock (`0x51`) is the closest thing. Adding power-off would need a capture of a
real shutdown command, if a newer official app ever adds one.
