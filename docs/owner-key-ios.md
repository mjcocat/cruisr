# Getting your owner key on iPhone (no Android)

The scooter only obeys its **owner key**: six bytes (12 hex digits) that are really just your
NAVEE account's numeric **user ID** with an `88` marker byte. You need it **once**. After that,
our app connects over Bluetooth with no account and no internet.

The scooter never hands this key back — it only accepts or rejects a key you offer — so you can't
just "read it off" over Bluetooth. Here's how to get it on an iPhone, easiest first.

## Which route is for you?

In the app, **Get my owner key** offers two options:

- **Option 1 · Recommended — scooter already in the NAVEE app:** **Sign in with NAVEE**. Cruisr sends your
  email, password and the picture code to NAVEE's login (`lj.naveetech.com/tundra-api/login`) once, reads the
  `userId` from the reply and turns it into the key. Nothing but the key is kept. If you signed up with
  Apple, Google or Facebook, use **Can't sign in?** (the Proxyman capture in Route 2 below).
- **Option 2 — new or removed scooter:** **Set up as new** (Route 1 below).

The rest of this page documents each route in detail, including ones the app no longer shows.

## Route 1 — Make a new key (recommended for new scooters)

In the app: **Get my owner key → "Set up as new"**. We generate a random `88`-marked key, and the next
unowned scooter you connect to adopts it as its owner, exactly like the NAVEE app binding it to an
account. No account, no capture, no computer.

Caveat: while the scooter holds *our* key, the official app can't own it at the same time. NaveeApp
doesn't send the release command (deliberately, like Volt's iOS port), so there's no "hand it back"
from here yet: choose Route 2 if you want to keep the NAVEE app (Find My, firmware updates).

## Route 2 — Use your NAVEE account user ID (both apps coexist)

Your owner key is your account's user ID packed into six bytes. If you reconstruct the key from that
number, it's **identical** to the one the official app uses — so both apps work against the same
scooter, no releasing required. In the app, open **Owner key**, type the number into **NAVEE account
user ID**, and tap **Use this ID**.

You just need that number. Here's how to read it off your iPhone.

### Capture it from the NAVEE login (friendliest, no computer)

NAVEE's app gets your user ID from its own login server. You can watch that one response on your own
phone — it's your data, and your password never leaves the NAVEE app.

1. Install **Proxyman – Capture HTTPS** from the App Store (free tier is enough). It captures your
   phone's own traffic through a local on-device VPN — no Mac, no jailbreak.
2. Open Proxyman and follow its one-time setup: install its certificate (Settings → General → VPN &
   Device Management → trust the Proxyman profile) and enable full trust for it under
   **Settings → General → About → Certificate Trust Settings**.
3. Start capturing in Proxyman, then open the **NAVEE** app and **sign out, then sign back in**. The
   fresh login is what carries your user ID.
4. Back in Proxyman, filter for the host **`lj.naveetech.com`** and open the **login** request. In the
   **Response** body, find **`userId`** — a number up to 10 digits long. That's it.
5. Type that number into our app's **NAVEE account user ID** field and tap **Use this ID**. You can
   delete Proxyman and remove its certificate afterward.

> Note: the login host and `userId` field are community-documented from the NAVEE app and may differ
> by app version or region. If you don't see `lj.naveetech.com`, look for the login/sign-in POST to a
> `*.naveetech.com` host and the numeric `userId` in its response. The app validates whatever you
> enter by connecting to the scooter, so a wrong number simply won't take.

### If you'd rather not touch your login — sniff the Bluetooth owner-check

The owner-check the official app sends is **unencrypted**. With a cheap BLE sniffer (e.g. an nRF52840
dongle running in Wireshark), capture the official iOS app connecting to the scooter once, find the
frame that starts `55 aa 00 30 09`, and read the **six identity bytes** that follow the key-index and
role bytes. Paste those 12 hex digits straight into the owner-key field. More fiddly than Proxyman,
but it never involves your account.

### Borrow an Android phone once

Install NAVEE on any Android phone, sign in, run the `pairscooter.jjricks.com` helper, and read off
the 12-character key. One time, then never again.

## After you have it

- Keep the key private — anyone with it can control the scooter.
- Our app keeps it in the iPhone's Keychain, on this device only (not in backups), so **write it down
  somewhere safe** once it connects.
- The key only goes to a scooter you've connected to before, or to one you confirm: a new or reset scooter
  takes the first key it's offered.
- The same key works for both your UT5 Max and ST3 Pro only if they're bound to the **same** NAVEE
  account; otherwise capture each account's user ID separately.

## How it maps in code (for the write-up to the Volt author)

`NaveeCore/OwnerKey.swift` already implements every route:

- `OwnerKey.generate()` — Route 1, a random `88`-marked key.
- `OwnerKey.fromUserID(_:)` — Route 2, packs the decimal user ID into six big-endian bytes, stamping
  `0x88` when the top byte would be zero (matching the official app).
- `OwnerKeyExtraction.fromAuthFrame(_:)` — the BLE-sniff route, pulls the identity out of a captured
  `0x30` frame.
- `OwnerKeyExtraction.parse(_:)` — reads an identity out of a Volt setup/backup file.

The iPhone-specific contribution here is surfacing the **decimal user-ID entry** in the UI and
documenting the **Proxyman login-capture** route, since the Android app's logcat capture has no iOS
equivalent.
