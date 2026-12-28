# BNPB Privacy Policy & Personal Usage Guidelines

Effective date: December 27, 2026

## Overview
BNPB is designed with a "local-first" philosophy. Your contact insights, 
interaction history, and personal reflections are stored and processed entirely 
on your device. No data is uploaded to remote servers for processing unless you
turn on the optional AI connector described below, and the developers have no
access to your information.

## Data storage & encryption
- All contact details, interaction history, prayer requests, and notification
  preferences are written to an encrypted SQLCipher database.
- When you mark a prayer request as prayed for, BNPB records the date in the
  same encrypted database. This log travels with your prayer requests in sync
  and backups, and nowhere else.
- When you mark a person on your prayer list as prayed for, BNPB records the
  date the same way. This log travels with your contacts in sync and backups,
  and nowhere else.
- The encryption key is generated locally and saved in the device key store via
  Flutter Secure Storage (e.g., Keychain on iOS/macOS, Keystore on Android). 
  This key never leaves your device.
- If platform secure storage is unavailable, the database key is saved in a
  private fallback file named `.db_key` in the app's support directory with
  owner-only permissions; BNPB uses it only while secure storage is
  unavailable, migrates it back to the key store once secure storage works
  again, and “Securely purge all data” overwrites it.
- On-device analytics (such as time investment charts and interaction gaps) are 
  calculated locally from your encrypted data. No usage metrics are transmitted 
  to any external service.

## Sync & Backups
BNPB provides options to keep your data safe across devices:
- **Local Sync and Google Drive Sync:** BNPB exchanges delta files (only what
  changed) rather than database copies. Sync encryption is required before
  BNPB imports or exports sync files: while encryption is off, sync is paused.
  You can explicitly opt in to unencrypted sync in Settings after a warning;
  while unencrypted sync is on, sync files are plain JSON that anyone with
  access to the sync folder can read.
- **Sync encryption:** With sync encryption on, new sync files from updated
  devices are encrypted with AES-256-GCM using a random sync key; run "Encrypt
  existing sync files" to convert older ones. The sync key is kept in the sync
  folder as `bnpb-sync-key.json`, wrapped with a key derived from your sync
  passphrase (at least 12 characters) by Argon2id (64 MiB, 3 passes), and
  optionally with a recovery code shown once. Each device stores only the sync
  key in its device key store, never the new passphrase. A passphrase from the
  earlier sync encryption of BNPB 1.25 stays in the device key store until no
  sync file written with it is left. If the sync folder's key changes, a device
  keeps its earlier key, only to read files written under it, until they are
  re-encrypted. A device with the sync key does not import unencrypted sync
  files. Turning encryption off converts existing files back first and records
  the choice to continue with unencrypted sync.
- **Recovery:** On a new device or after a reinstall, enter the passphrase or
  the recovery code. If both are lost and no device still has the sync key, the
  encrypted sync copy cannot be recovered; the data on your devices is not
  affected. Anyone who gets the key file (for example, through your Google
  account) can try to guess the passphrase offline, so use a long, generated
  passphrase kept in a password manager.
- **Converting files:** Converting sync files writes each new copy as a new file
  and permanently deletes the old one (not to Drive's Trash) only after
  checking the copy. A cloud-synced local folder (iCloud, Dropbox, OneDrive)
  may keep earlier versions of deleted files under its own retention rules.
  Files written by BNPB 1.25 with the earlier sync passphrase (AES-256-CBC with
  HMAC-SHA256, PBKDF2) can still be read and are converted too.
- **Google Drive Sync:** Uses a regular visible Drive folder named `BNPB-Sync`
  (not the App Data Folder). BNPB requests only `drive.file` for that folder;
  it asks for `drive.readonly` only when you turn on Automatic CSV import in
  Settings. While the app is open in the foreground, BNPB checks
  that folder and uploads your changes about every 10 seconds so your devices
  stay in step. It never syncs in the background and sends nothing anywhere
  except your own Google Drive.
- **Google Identity:** When signing in for Google Drive sync, BNPB only uses your 
  identity to facilitate the connection to your storage. We do not store your 
  profile information or track your Google account activity.
- **Sync files are not pruned automatically.** BNPB writes new delta files as
  changes happen and keeps them in the sync folder until you delete them;
  converting files deletes the old file only after checking a verified copy.
- **Deleted records are kept as soft-delete tombstones** in the local database
  and future sync files so other devices delete them too. Tombstones are not
  pruned automatically; “Securely purge all data” removes them on that device.
  A deleted contact's visible history and reminders disappear from the app
  immediately.
- **Automatic CSV import (off by default):** When you turn on Automatic CSV
  import in Settings, BNPB asks for the `drive.readonly` scope and uses it to
  read the newest `tempo_records_automatic*.csv` or
  `stt_records_automatic*.csv` file in your configured time tracking folder
  (default `Time Track`). It parses only rows tagged `Contact` and stages them
  for review; the CSV stays in your Google Drive and is not uploaded elsewhere.
  Staged candidates, raw comments, and decisions sync like other data if sync
  is enabled.

## Local MCP server (optional, macOS)
- **Off by default.** The local Model Context Protocol server runs only when
  you enable it in Settings, only on this Mac, and only while the app is
  unlocked. It binds to loopback (`127.0.0.1`) and is not reachable from the
  local network or the internet.
- **Authenticated.** Each installation gets a random bearer token kept in the
  platform secure store. The server rejects missing or wrong tokens, browser
  origins, non-loopback hosts, and oversized requests.
- **Least privilege.** MCP clients can read the Tempo review queue, stage
  draft resolutions, dismiss or restore queue candidates, and add, rename,
  set the nickname, location or stage of, or delete a contact (changes sync
  like any edit you make). They cannot read or write a contact's email,
  phone or notes, or write interaction history or prayer data, and
  staging does not create an Interaction; you apply the drafted batch in BNPB.
- **The client is outside BNPB's boundary.** A local MCP client receives the
  data you request and may send it to its own model provider, including a
  cloud AI service. BNPB cannot see or control what that client does with the
  response. The Settings warning says this before you enable the server.
- **No content logging.** BNPB does not log MCP request bodies, bearer tokens,
  contact data, or raw Tempo comments.

## AI connector (optional)
- **Off by default.** The AI connector does nothing until you deploy it in your
  own Cloudflare account, enter its address and token in Settings, and confirm
  what will be sent.
- **What leaves your device:** the name, nickname, place and stage of every
  contact, with a random contact ID. **What never does:** notes, interactions,
  prayers, relationships, email and phone.
- **When it is sent:** when you turn the connector on, when you tap "Publish
  again", and after you apply changes. Never in the background.
- **Where it is kept:** in the Cloudflare Worker you own, encrypted with a key
  derived from your sync token. The Worker needs that token to answer an AI
  app, so anyone who controls your Cloudflare account could read the data. The
  Worker keeps no request logs.
- **Who can read it:** AI apps you connect with your access password. The AI
  app receives the data it asks for and may send it to its own model provider.
  BNPB cannot see or control what that app does with it.
- **Changes need your review.** An AI app can only queue additions, edits and
  deletions of those same fields. Nothing changes in BNPB until you apply it in
  Settings.
- **Turning it off** erases the published contacts and the queued changes and
  disconnects every AI app. Cloudflare may keep recovery copies of the
  encrypted storage for up to 30 days. If the connector cannot be reached, BNPB
  tells you, and you can delete the Worker in Cloudflare instead.

## Permissions & Notifications
- **Notifications:** Reminders for follow-ups and prayer updates are managed by the 
  operating system's local notification service.
- **Precise Scheduling (Android):** On Android 12+, we may request the "Exact Alarm" 
  permission. This is used solely to ensure your reminders fire at the precise 
  minute requested, rather than being delayed by system battery-saving measures.
- **Biometrics:** If enabled, BNPB uses system-level biometric prompts (Face ID, 
  Touch ID, or Android Biometric) to unlock the app. The app never sees or 
  stores your biometric data.
- **App lock:** When a passcode is set, BNPB re-locks after the app has been in
  the background for the auto-lock period you choose in Settings (1 minute by
  default) and stops the local MCP server while locked.

## Exports
- CSV, PDF, and JSON exports are created on demand and stay local until you 
  explicitly share or move them.
- **Encrypted archives (.zip)** use AES-256 encryption to protect exported data. 
  You are responsible for the security of the passphrase used for these files.
- Selected-contact exports include only the chosen contacts' fields and their 
  related interactions, relationships, prayer requests, and prayer-list 
  memberships; JSON and encrypted exports omit the device identifier. Full
  backup payloads, sync delta payloads, and sync delta file names include it.

## Deterministic features
Features such as interaction quick-log parsing are computed
deterministically on-device with plain rules and regular expressions. They do not use a
language model, embeddings, or any network service, and no data about
them leaves the device. BNPB no longer contains any in-app AI: the
previous on-device model, cloud API clients, and semantic search were
removed, and the local MCP server and AI connector above are the only ways to
involve an external model.

## Deletion & retention
- The “Securely purge all data” action in Settings overwrites the encrypted 
  database, removes local backups, clears encryption keys (including the sync 
  key and any earlier sync passphrase), overwrites the sync files in a local 
  sync folder (the shared, passphrase-protected key file is left for your other 
  devices), removes any 
  leftovers from the removed in-app AI features (provider keys, `ai.*` 
  preferences, downloaded model files, and the vector index), and cancels 
  all scheduled notifications. When Google Drive sync is signed in, the purge 
  dialog also offers "Also delete sync files from Google Drive" (off by default) 
  to permanently delete every file in the BNPB-Sync folder in your Google Drive 
  and sign out of Google; if that remote delete fails, BNPB reports the purge 
  as not complete while local data is still removed. If the AI connector is on, 
  it is turned off and its published copy erased; when it cannot be reached, 
  BNPB says the purge is not complete so you can try again.
- Deleting a contact hides the contact and its associated history and
  reminders immediately; the records remain only as soft-delete tombstones
  for sync until “Securely purge all data” removes them.

## Do Not Track & Global Privacy Control
BNPB does not track you across websites or apps, and we do not sell or share
personal information.
- Our website is a static page with no cookies, analytics, or tracking scripts,
  and the app includes no analytics or tracking SDKs.
- Because there is no tracking, sale, or sharing to opt out of, the website and
  app do not change behavior when they receive a Do Not Track (DNT) browser
  signal or a Global Privacy Control signal (the `Sec-GPC: 1` request header or
  `navigator.globalPrivacyControl`).

## Your privacy rights & contact
- BNPB is a personal, local-first tool. We do not operate a server that holds
  your data, and we do not sell personal information or share it for
  cross-context behavioral advertising.
- BNPB is operated by Tony Wang (@Shir0o). Privacy requests and questions can
  be raised at https://github.com/Shir0o/bnpb/issues.
- You can access, correct, export, or delete your data directly in the app.
  Deleting a contact hides it and its history immediately; “Securely purge all
  data” removes the local database, backups, keys, and local sync files.
  Because the data is on your devices, in your own Google Drive and, if you
  use the AI connector, in your own Cloudflare account, the developer cannot access or delete it for you.
- If you are a California resident, you have the right to know what personal
  information is collected, to correct or delete it, to opt out of its sale or
  sharing (we do neither), and not to be discriminated against for exercising
  these rights. Use the in-app controls above to make a request, or raise
  privacy questions at https://github.com/Shir0o/bnpb/issues. We will respond
  to requests about this policy within 45 days.

## Personal usage guidelines
- **Responsibility:** You are responsible for the data you collect. Ensure you 
  respect the privacy and consent of the individuals in your address book.
- **Non-Commercial:** BNPB is a personal tool. Do not sell or commercialize the 
  personal data of others stored within the app.
- **Compliance:** Follow local regulations (such as GDPR or CCPA) regarding 
  personal data management and the storage of sensitive information.

## Questions & changes
BNPB is a personal tool. Please report any security concerns or policy gaps at
https://github.com/Shir0o/bnpb/issues.

We will announce material changes to this policy in the release notes for the
app version that carries them, update the effective date above, and publish the
revised policy in the app and on this website. Continued use after the
effective date means acceptance; if you do not agree, stop using BNPB and use
“Securely purge all data” to delete your local data.
