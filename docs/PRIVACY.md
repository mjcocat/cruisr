# Cruisr privacy policy

_Last updated: December 13, 2026 (crash reports you choose to send)_

Cruisr is an app for NAVEE electric scooters. It talks to your scooter directly over Bluetooth. Cruisr has no
accounts, and does not sell or share your data. The only things ever sent to the developer are a message you
write, a crash report, or a model check report from beta (TestFlight) builds, and only when you tap Send (below).

## What stays on your iPhone

- **Your owner key** (the identity your scooter accepts) is stored in the iOS Keychain on your iPhone. With
  iCloud sync on, it's kept in iCloud Keychain instead (below).
- **Your scooters, rides and charging history** are stored in Cruisr's own files on your iPhone. They are
  included in your iPhone's own backups (iCloud or computer) like any app's files. Cruisr only uploads them
  if you turn on iCloud sync (below).
- **Settings** are stored on your iPhone.

Deleting Cruisr deletes all of this from your iPhone.

## iCloud sync (optional, off by default)

If you turn on **Sync with iCloud** in App settings, Cruisr keeps your rides (including their GPS routes),
charging history, maintenance reminders and saved scooters (names, models and serial numbers) in your own
private iCloud database, so they match on your other iPhones and iPads. This uses Apple's CloudKit: the data
sits in your iCloud account, counts toward your iCloud storage, and is not visible to us or anyone else.
Apple's privacy policy applies.

With sync on, your **owner key** and the keys of scooters shared with you go in **iCloud Keychain**, not in
the database above. iCloud Keychain is end-to-end encrypted: neither Apple nor we can read it, and it only
reaches your own devices, which need your device passcode and Apple ID two-factor authentication. That way a
new iPhone can connect to your scooter straight away. Turning sync off stops syncing; to remove the
copy in iCloud, go to iOS Settings → your name → iCloud → Manage Account Storage → Cruisr.

## Permissions

- **Bluetooth:** to connect to your scooter.
- **Location:** for turn-by-turn navigation, the range check, and recording your rides. With "Always" allowed,
  rides can be recorded while Cruisr is in the background. Your location is never sent to us; we have no
  servers.
- **Face ID:** only if you turn on the optional app lock, or when you show your PIN, release your scooter or
  change your owner key. Face ID is handled by iOS; Cruisr never sees your face data.

## Services Cruisr uses

- **NAVEE's sign-in (optional, once).** If you choose "Sign in with your NAVEE account" to get your owner key,
  Cruisr sends the email, password and picture code you type straight to NAVEE's server
  (`lj.naveetech.com`) over HTTPS, the same way the NAVEE app signs in, and reads your user ID from the reply.
  Cruisr does not save your email, password or NAVEE's sign-in token, and sends nothing to us (we have no
  servers). NAVEE's privacy policy applies to that request. You can skip this and enter your key another way.

- **Apple Maps** for map display, place search, directions and place names. Apple's privacy policy applies:
  <https://www.apple.com/legal/privacy/>.
- **AWS Terrain Tiles** (Amazon's Registry of Open Data, Mapzen's terrain set) for terrain heights along
  routes and around you on the range map. Cruisr downloads whole map tiles (each about 15 km across), not
  your coordinates, and sends nothing that identifies you: <https://registry.opendata.aws/terrain-tiles/>.
- **Open-Meteo** for weather. Cruisr sends your position (or a chosen start point) for the current
  temperature and wind, and nothing that identifies you: <https://open-meteo.com/en/terms>.

## Model check reports (TestFlight beta builds only, optional)

Beta builds of Cruisr have a **Help test this model** check that a tester can run on their own scooter. It
walks you through a few steps and then shows what it will send; nothing is sent unless you tap **Send**. A
report goes over HTTPS to the developer's server and contains:

- your scooter's model, its two-letter region code (for example "US") and its firmware versions;
- what the scooter reported during the check (battery, speed, drive mode, settings and similar readings);
- the Bluetooth messages exchanged during the check, with the owner key, serial numbers and PIN removed;
- the results of any settings the check switched and restored, and your answers and notes;
- the Cruisr version, iOS version and iPhone model;
- an email address, only if you choose to type one so we can reply.

It never contains your owner key, your scooter's serial number, Bluetooth address or nickname, your PIN, or
your location. Reports are used only to check and fix Cruisr's support for scooter models, are not shared with
anyone, and are deleted on request (email cruisr@niiice.com or open an issue, quoting the report ID the app
showed you). The App Store version of Cruisr doesn't include the check.

## Crash reports (optional)

If Cruisr crashes, freezes, or is stopped by iOS, your iPhone hands Cruisr a report about it the next time
you open the app (Apple's MetricKit). Cruisr keeps the last few on your iPhone under **You → Crash reports**.
Nothing is sent unless you tap **Send to the developer** there (or share the file yourself). A report goes over
HTTPS to the developer's server and contains:

- what went wrong (for example the kind of crash or how long the app froze) and where in Cruisr's code;
- the Cruisr version, iOS version and iPhone model;
- a note, only if you type one.

It never contains your location, owner key, scooter serial numbers, PIN or anything about your rides. Reports
are used only to fix Cruisr, are not shared with anyone, and are deleted on request (email cruisr@niiice.com,
quoting the reference the app showed you). You can delete the reports on your iPhone at any time.

## Contact us (optional)

**You → Contact us** sends your message to the developer over HTTPS, with the Cruisr version, iOS version,
iPhone model and, if one is connected, your scooter's model (not its serial). Your email address is included
only if you type one, so we can reply. Messages are used only to answer you and improve Cruisr.

## Who's connected (scooters shared with family)

A scooter connects to one phone at a time, so for scooters shared between family members Cruisr tells the
others which phone has it. When your iPhone connects to a shared scooter, lets it go, and every few minutes
while connected, Cruisr saves a small note in Apple's iCloud public database: the name you gave this iPhone in
App settings (if any), whether it's connected and since when, a random ID for this install, and for the owner,
their name for the scooter. The note is encrypted with a key made from that scooter's owner key and serial, and
filed under a code made from the same two values, so only phones that hold the scooter's key can find or read
it. Neither we nor Apple can read it. Cruisr only writes notes for scooters that are shared, and you can turn
it off with **Show family who's connected** in App settings, which also deletes this iPhone's notes. It needs
you to be signed in to iCloud.

## Data we collect

Cruisr contains no analytics, advertising or tracking code. The only data that leaves your iPhone for the
developer is a message, a crash report or (in beta builds) a model check report, and only when you send one.

## Contact

Questions about this policy: email <cruisr@niiice.com> or open an issue at
<https://github.com/mjcocat/cruisr/issues>.
