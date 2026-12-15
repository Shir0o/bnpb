# BNPB Privacy Policy & Personal Usage Guidelines

**Last updated:** December 2026

## Overview
BNPB is designed with a "local-first" philosophy. Your contact insights, 
interaction history, and personal reflections are stored and processed entirely 
on your device. No data is uploaded to remote servers for processing, and the 
developers have no access to your information.

## Data storage & encryption
- All contact details, interaction history, prayer requests, and notification
  preferences are written to an encrypted SQLCipher database.
- When you mark a prayer request as prayed for, BNPB records the date in the
  same encrypted database. This log travels with your prayer requests in sync
  and backups, and nowhere else.
- The encryption key is generated locally and saved in the device key store via
  Flutter Secure Storage (e.g., Keychain on iOS/macOS, Keystore on Android). 
  This key never leaves your device.
- On-device analytics (such as time investment charts and interaction gaps) are 
  calculated locally from your encrypted data. No usage metrics are transmitted 
  to any external service.

## Sync & Backups
BNPB provides options to keep your data safe across devices:
- **Local Sync and Google Drive Sync:** BNPB exchanges delta files rather than
  database copies. When you set a shared sync passphrase in Settings, new sync
  files are encrypted with AES-256-CBC and HMAC-SHA256 using a PBKDF2-HMAC-SHA256
  key derived from that passphrase. Use the same passphrase on every device.
  Without the passphrase, encrypted files cannot be read; files written before a
  passphrase is set remain plaintext.
- **Google Drive Sync:** Uses a regular visible Drive folder named `BNPB-Sync`
  (not the App Data Folder), with only the Drive file and read-only scopes
  needed for that folder. While the app is open in the foreground, BNPB checks
  that folder and uploads your changes about every 10 seconds so your devices
  stay in step. It never syncs in the background and sends nothing anywhere
  except your own Google Drive.
- **Google Identity:** When signing in for Google Drive sync, BNPB only uses your 
  identity to facilitate the connection to your storage. We do not store your 
  profile information or track your Google account activity.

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

## Permissions & Notifications
- **Notifications:** Reminders for follow-ups and prayer updates are managed by the 
  operating system's local notification service.
- **Precise Scheduling (Android):** On Android 12+, we may request the "Exact Alarm" 
  permission. This is used solely to ensure your reminders fire at the precise 
  minute requested, rather than being delayed by system battery-saving measures.
- **Biometrics:** If enabled, BNPB uses system-level biometric prompts (Face ID, 
  Touch ID, or Android Biometric) to unlock the app. The app never sees or 
  stores your biometric data.

## Exports
- CSV, PDF, and JSON exports are created on demand and stay local until you 
  explicitly share or move them.
- **Encrypted archives (.zip)** use AES-256 encryption to protect exported data. 
  You are responsible for the security of the passphrase used for these files.

## Deterministic features
Recurring routines, follow-up recommendations, and scripture-reference
parsing are computed deterministically on-device from your Interaction
history with plain rules and regular expressions. They do not use a
language model, embeddings, or any network service, and no data about
them leaves the device. BNPB no longer contains any in-app AI: the
previous on-device model, cloud API clients, and semantic search were
removed, and the local MCP server above is the only way to involve an
external model.

## Deletion & retention
- The “Securely purge all data” action in Settings overwrites the encrypted 
  database, removes local backups, clears encryption keys, removes any 
  leftovers from the removed in-app AI features (provider keys, `ai.*` 
  preferences, downloaded model files, and the vector index), and cancels 
  all scheduled notifications.
- Deleting a contact removes all associated history and reminders from the 
  local database immediately.

## Personal usage guidelines
- **Responsibility:** You are responsible for the data you collect. Ensure you 
  respect the privacy and consent of the individuals in your address book.
- **Non-Commercial:** BNPB is a personal tool. Do not sell or commercialize the 
  personal data of others stored within the app.
- **Compliance:** Follow local regulations (such as GDPR or CCPA) regarding 
  personal data management and the storage of sensitive information.

## Questions & changes
BNPB is a personal tool. 
Please report any security concerns or policy gaps through the official 
support channels.
