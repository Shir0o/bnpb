# BNPB

BNPB is a personal relationship manager built with Flutter. It keeps contact
context, reminders, prayer requests, and interaction history completely offline
while offering analytics and export tooling.

## Security & privacy

- Contact data is stored in an encrypted SQLCipher database. The encryption key
  is generated on-device and saved via the platform key store.
- When you mark a prayer request as prayed for, the date is kept in that
  encrypted database and included in Google Drive sync and JSON/encrypted
  backups along with the request.
- Optional passcode and biometric gating prevents casual access to the app. The
  lock screen appears on launch whenever a passcode is configured.
- CSV, PDF, JSON, and encrypted archive exports allow selective field inclusion. AES
  encrypted archives require a user-supplied passphrase.
- A “Securely purge all data” action overwrites and deletes the encrypted
  database, clears backups, removes credentials, and cancels notifications.
- BNPB contains no in-app AI. Recurring routine detection, follow-up
  recommendations, and scripture-reference parsing are deterministic
  on-device rules, not model inference. An optional local MCP server
  (macOS) lets a user-chosen external MCP client read the Tempo review
  queue, stage drafts, and add or edit contacts (never email, phone or notes); the app can guarantee the local transport only, not what that
  client does with the response.
- An optional AI connector (Settings → AI connector, off by default) publishes
  contacts' names, nicknames, places and stages to a Cloudflare Worker you
  deploy yourself, so an AI app such as Claude can look people up and queue
  changes. It never publishes notes, interactions, prayers, relationships,
  email or phone, and no change applies until you review it in BNPB. See
  [mcp/README.md](mcp/README.md).
- With Google Drive sync on, BNPB checks and uploads to your Drive sync folder
  about every 10 seconds while the app is open in the foreground, and never in
  the background. Data goes only to your own Google Drive.
- See the [Privacy Policy & Personal Usage Guidelines](docs/privacy_policy.md)
  for a detailed breakdown of how the app handles sensitive information.

## Documentation

- [Contributing Guidelines](CONTRIBUTING.md)
- [Architecture & Technical Design](docs/ARCHITECTURE.md)
- [Release Process & Pipeline](RELEASING.md)
- [Release Notes](RELEASE.md)
- [Domain Glossary & Context](CONTEXT.md)
- [Privacy Policy & Personal Usage Guidelines](docs/privacy_policy.md)
- [Optional facial recognition pipeline research](docs/facial_recognition_pipeline.md)
- [ADR 0001 – Platform Selection](docs/adr/0001-platform.md)
- [ADR 0002 – Release Automation Pipeline](docs/adr/0002-release-automation.md)
- [ADR 0003 – Deterministic On-Device Pattern Detection](docs/adr/0003-deterministic-on-device-pattern-detection.md)
- [ADR 0007 – Multi-provider AI and dynamic model catalog](docs/adr/0007-multi-provider-ai-and-dynamic-model-catalog.md) (superseded — in-app AI removed)
- [MVP Scope & Milestones](docs/mvp.md)

## Development

Run the usual Flutter commands during development:

```bash
flutter pub get
flutter analyze
flutter test
```

### Architecture Overview

The Flutter app follows a layered structure so that UI, orchestration, and data
concerns remain isolated:

- `lib/repositories/` – Aggregates data from the local database and exposes
  higher-level analytics or preference APIs.
- `lib/services/` – Coordinates platform integrations such as exports, calendar
  sync, and reminder scheduling.
- `lib/db/` – Sqflite helper used by repositories to persist contacts and
  related records.
- `lib/models/` – Domain entities shared across layers.
- `lib/screens/` & `lib/widgets/` – Presentation layer widgets and composition
  roots.

This structure keeps business rules testable while allowing the presentation
layer to stay declarative.
