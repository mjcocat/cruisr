# Cruisr privacy policy

_Last updated: December 3, 2026_

Cruisr is an app for NAVEE electric scooters. It talks to your scooter directly over Bluetooth. Cruisr has no
servers and no accounts, and it does not collect, sell or share your data.

## What stays on your iPhone

- **Your owner key** (the identity your scooter accepts) is stored in the iOS Keychain on your iPhone.
- **Your scooters, rides and charging history** are stored in Cruisr's own files on your iPhone. They are
  included in your iPhone's own backups (iCloud or computer) like any app's files, and Cruisr never uploads them
  anywhere else.
- **Settings** are stored on your iPhone.

Deleting Cruisr deletes all of this.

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
- **Open-Meteo** for route elevation and weather. Cruisr sends coordinates (points along a planned route,
  and your position for the current weather) and nothing that identifies you: <https://open-meteo.com/en/terms>.

## Data we collect

None. Cruisr contains no analytics, advertising or tracking code.

## Contact

Questions about this policy: open an issue at <https://github.com/mjcocat/cruisr/issues>.
