# Setting up your scooter on iPhone

A NAVEE scooter only answers to its **owner key**: six bytes (12 hex digits) that are really just your
NAVEE account's numeric **user ID** with an `88` marker byte. Cruisr needs it **once**. After that it
connects over Bluetooth with no account and no internet.

Because the scooter holds exactly one owner key and rejects any other, you can only do this for a scooter
you already own and have with you. Cruisr has no way to reach a scooter you don't own, and no way to
override the key a scooter is already set up with.

In the app, **Get my owner key** offers two options.

## Option 1 (recommended) — your scooter is already set up in the NAVEE app

Tap **Sign in with NAVEE** and enter your own NAVEE email, password and the picture code. Cruisr signs in to
NAVEE's login server (`lj.naveetech.com`) once, the same way the official app does, and reads back *your own*
account's user ID, which is your owner key. Both apps then keep working on the scooter.

- Your password goes only to NAVEE, over HTTPS, for that one sign-in, and is never saved.
- Cruisr reads only the account you sign in to. It cannot read anyone else's account or key.
- Nothing is kept but the key, on this iPhone, in the Keychain.

If you sign in to NAVEE with Apple, Google or Facebook there is no password to use here. If you already know
your NAVEE account's numeric user ID, you can enter it directly under **Already know your NAVEE user ID?** —
the app turns it into the key and confirms it by connecting to your scooter.

## Option 2 — your scooter isn't linked to any account yet

Tap **Set up as new**. Cruisr makes a fresh key, and a scooter that isn't bound to any account adopts it the
first time you connect — exactly what the NAVEE app does when you add a new scooter. Use this for a scooter
you own that is new, or that you've reset in the NAVEE app.

A scooter that already belongs to an account keeps its owner and will not accept the new key, so this can't be
used on someone else's scooter. If you later want the official app to own it again, release it (NAVEE's own
app can also re-add it).

## After you're set up

- Keep your owner key private — it's tied to your NAVEE account.
- Cruisr stores it in the iPhone Keychain, on this device only.
- The same key works for two scooters only if they're bound to the **same** NAVEE account.

## For developers

The key logic lives in `NaveeKit/Sources/NaveeCore/OwnerKey.swift`:

- `OwnerKey.generate()` — Option 2, a random `88`-marked key for an unbound scooter.
- `OwnerKey.fromUserID(_:)` — Option 1, packs your account's decimal user ID into six big-endian bytes,
  stamping `0x88` when the top byte would be zero (matching the official app).

The protocol and key format are ported from the open-source
[Volt](https://github.com/JJRicks/volt) project.
