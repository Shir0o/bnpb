# Database key fallback storage

How BNPB keeps the SQLCipher key available when a platform's secure storage is
temporarily or permanently unavailable.

- Status: accepted
- Date: 2026-12-16

## Context

The SQLCipher key is normally stored in Flutter Secure Storage (Keychain on
Apple platforms, Keystore-backed storage on Android). On some macOS and Linux
environments secure storage can fail during startup; the app previously failed
to open the database and showed a blank page. A fallback file, `.db_key` in the
application support directory, keeps existing data readable in that case.

A plaintext fallback weakens the "key never leaves the device key store"
guarantee if an attacker can read the app support directory. Removing it
outright would strand existing installs whose key exists only in that file, and
would make the app unusable on platforms where secure storage is unavailable.

## Decision

1. Keep reading `.db_key` for compatibility and keep writing it **only** when a
   secure-storage read/write fails. It is never used when the key store is
   working.
2. Keep the fallback inside the app's private support directory, and include it
   in `SecurityService.secureDeleteAllData()` so the purge flow overwrites and
   removes it alongside the database and other keys.
3. Disclose the fallback in the privacy policy and docs rather than implying the
   key is always in the OS key store.
4. Treat removal as a future migration: first verify that every supported
   platform has reliable secure storage, then migrate any remaining `.db_key`
   into secure storage and delete the file. Until then, fail-closed behavior is
   not enabled because it could make existing local data unopenable.

## Alternatives considered

- **Remove the fallback immediately and fail closed.** Strongest guarantee, but
  it risks data loss on installs whose key was saved before secure storage
  became reliable and breaks startup on affected macOS/Linux setups.
- **Encrypt `.db_key` with a key stored in preferences or a fixed secret.** This
  only obfuscates the key; anyone who can read the support directory can read
  both. Rejected as security theater.
- **Use the database file as the key store or derive it from a user passcode.**
  There is no existing app-wide passcode on every install; adding mandatory
  passcode setup would block access to existing local data.

## Consequences

The key remains recoverable on platforms where the OS key store fails, at the
cost of a documented plaintext fallback in the app support directory. The
privacy policy tells users this, and full purge removes the fallback. Future
work can remove the fallback after a migration and platform verification.
