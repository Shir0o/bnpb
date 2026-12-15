/// Privacy policy and personal usage guidance displayed inside the app.
const String kPrivacyPolicyText = '''
BNPB Privacy Policy & Personal Usage Guidelines

Last updated: December 2026

Overview
BNPB is designed with a "local-first" philosophy. Your contact insights, 
interaction history, and personal reflections are stored and processed entirely 
on your device. No data is uploaded to remote servers for processing, and the 
developers have no access to your information.

Data storage & encryption
• All contact details, interaction history, prayer requests, and notification
  preferences are written to an encrypted SQLCipher database.
• When you mark a prayer request as prayed for, BNPB records the date in the
  same encrypted database. This log travels with your prayer requests in sync
  and backups, and nowhere else.
• The encryption key is generated locally and saved in the device key store via
  Flutter Secure Storage (e.g., Keychain on iOS/macOS, Keystore on Android). 
  This key never leaves your device.
• On-device analytics (such as time investment charts and interaction gaps) are 
  calculated locally from your encrypted data. No usage metrics are transmitted 
  to any external service.

Sync & Backups
BNPB provides options to keep your data safe across devices:
• Local Sync and Google Drive Sync exchange encrypted delta files, not copies 
  of the database. When you set a shared sync passphrase in Settings, new sync 
  files are encrypted with AES-256-CBC and HMAC-SHA256 using a key derived from 
  that passphrase with PBKDF2-HMAC-SHA256. Use the same passphrase on every 
  device you sync. Without the passphrase, encrypted files cannot be read; files 
  written before a passphrase is set remain plaintext.
• Google Drive Sync uses a regular visible Drive folder named "BNPB-Sync" (not 
  the App Data Folder). BNPB requests only the Drive file and read-only scopes 
  needed for that folder.
• Google Identity: When signing in for Google Drive sync, BNPB only uses your 
  identity to facilitate the connection to your storage. We do not store your 
  profile information or track your Google account activity.

Deterministic features (no AI)
• BNPB contains no in-app AI. Recurring routines, follow-up
  recommendations, and scripture-reference parsing are computed
  deterministically on your device from your Interaction history with
  plain rules and regular expressions — no language model, no
  embeddings, no network service.
• Local MCP server (optional, macOS): When you enable the local MCP
  server in Settings, a user-chosen external MCP client on this Mac can
  read the Tempo review queue, stage draft resolutions, dismiss or restore
  queue candidates, and add, rename, locate, re-stage or delete contacts.
  The server
  binds to loopback (127.0.0.1) with a per-install token kept in the
  device key store, runs only while the app is unlocked, and cannot
  read or write contact email, phone or notes, or write interaction
  history or prayer data.
  The client is
  outside BNPB's boundary: it receives the data you request and may
  send it to its own model provider, including a cloud AI service. BNPB
  cannot see or control what that client does with the response.

Permissions & Notifications
• Notifications: Reminders for follow-ups and prayer updates are managed by the 
  operating system's local notification service.
• Precise Scheduling (Android): On Android 12+, we may request the "Exact Alarm" 
  permission. This is used solely to ensure your reminders fire at the precise 
  minute requested, rather than being delayed by system battery-saving measures.
• Biometrics: If enabled, BNPB uses system-level biometric prompts (Face ID,
  Touch ID, or Android Biometric) to unlock the app. The app never sees or
  stores your biometric data.

Exports
• CSV, PDF, and JSON exports are created on demand and stay local until you 
  explicitly share or move them.
• Encrypted archives (.zip) use AES-256 encryption to protect exported data. 
  You are responsible for the security of the passphrase used for these files.

Deletion & retention
• The “Securely purge all data” action in Settings overwrites the encrypted 
  database, removes local backups, clears encryption keys (including the sync 
  passphrase), removes any 
  leftovers from the removed in-app AI features (provider keys, ai.* 
  preferences, downloaded model files, and the vector index), and cancels 
  all scheduled notifications.
• Deleting a contact removes all associated history and reminders from the 
  local database immediately.

Personal usage guidelines
• Responsibility: You are responsible for the data you collect. Ensure you 
  respect the privacy and consent of the individuals in your address book.
• Non-Commercial: BNPB is a personal tool. Do not sell or commercialize the 
  personal data of others stored within the app.
• Compliance: Follow local regulations (such as GDPR or CCPA) regarding 
  personal data management and the storage of sensitive information.

Questions & changes
BNPB is a personal tool. Please report any security concerns or policy gaps 
through the official support channels.
''';
