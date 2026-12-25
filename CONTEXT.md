# BNPB Domain Context & Glossary

BNPB is an offline-first personal relationship companion built with Flutter. It helps users maintain relational context, reminders, prayer requests, and interaction histories while preserving strict user privacy with on-device encryption. BNPB contains no in-app AI; an optional local MCP server exposes read/stage access (plus name-only contact creation) to a user-chosen external MCP client, and an optional AI connector lets one read contacts' names, places and stages from the user's own Cloudflare Worker.

## Language

### Release & DevOps

**Release PR**:
An automated pull request opened and maintained by Release Please that collects merged conventional-commit changes, bumps the application semver version in `pubspec.yaml`, and appends formatted release notes to `RELEASE.md`.
_Avoid_: Changelog PR, bump commit

**Version Code (`versionCode`)**:
A monotonically increasing integer derived deterministically at build time from the Git tag (`major * 10000 + minor * 100 + patch`, e.g., `v1.2.0` -> `10200`). Replaces the legacy manual `+buildNumber` suffix in `pubspec.yaml`.
_Avoid_: Build number, patch code

**Internal Testing Track**:
The Google Play Console deployment track designated for private distribution to registered internal testers. Automated CI uploads land here as drafts by default.
_Avoid_: Beta track, closed testing (unless referring to public testing)

**Play App Signing**:
Google Play mechanism where CI signs app bundles with an upload key, and Google re-signs the final split APKs delivered to user devices using the app-signing key.

**Conventional Commit**:
A structured commit/PR title convention (`feat:`, `fix:`, `perf:`, `chore:`) parsed by Release Please to infer semantic version increments and format release notes.
_Avoid_: Freeform title

### Offline & Security

**SQLCipher Database**:
The local SQLite database encrypted with 256-bit AES cipher, with keys secured via platform keychain/KeyStore.
_Avoid_: Local cache, unencrypted DB

**Local MCP server**:
The app-hosted loopback server (macOS, behind the unlock gate) that serves a user-chosen external MCP client read and stage-draft tools over the Tempo review queue, plus `create_contact` for name-only contacts a staged row needs. It never holds the database key or opens the database, never edits or deletes contacts, and staging never writes relationship history.
_Avoid_: Cloud AI, in-app AI, embedded model

**AI connector**:
The optional, off-by-default Cloudflare Worker (`mcp/`) the user deploys in their own account, plus the Settings screen that talks to it. BNPB publishes a snapshot of names, nicknames, places and stages; an AI app reads it and queues changes. Distinct from the Local MCP server, which never leaves the Mac.
_Avoid_: Cloud sync, cloud backup

**Queued change**:
An addition, edit or deletion of a Contact that an AI app asked for through the AI connector. It waits outside BNPB and does nothing until the user reviews and applies it in Settings.
_Avoid_: Pending import, draft resolution


### Core Domain

**Contact**:
A person tracked in BNPB containing biographical details, custom fields, and relational interactions.
_Avoid_: User, lead, profile

**Name-only contact**:
A Contact with nothing recorded besides a name and, optionally, a location: no details, notes, stage, history, prayers, relationships, or pending review. Bulk delete warns when a selection includes anyone with more than this.
_Avoid_: Empty contact, blank contact

**Interaction**:
A logged engagement between the user and a Contact (e.g. coffee, call, meeting) with an optional timestamp, duration, and notes.
_Avoid_: Event, activity, transaction

**Prayer Request**:
A confidential prayer item associated with a Contact or maintained in the personal prayer list.
_Avoid_: Task, ticket

### Time Tracking Sync & Staging

**Time Tracking Record**:
An individual row exported by a time tracking app with an activity name, start/end timestamps, duration, comment, and tags (specifically tagged with `Contact`).
_Avoid_: STT event, time log item

**Candidate Interaction**:
An in-memory parsed representation of a Time Tracking Record mapped to potential BNPB Contact(s) and Interaction fields, staged for user review.
_Avoid_: Draft interaction, pending import

**Name marker**:
A user-configurable prefix (default `w/` or `with `) in a Time Tracking Record's comment that signals a contact name follows, used by the deterministic matcher to associate the record with a Contact. When no marker is present, the matcher scans the whole comment but requires a stronger name signature (full name, first+last, or nickname) to avoid false associations; a bare first name is only accepted directly after a marker.
_Avoid_: Pattern, regex, delimiter

**Import Staging Queue**:
A reviewable, dismissible queue presented on app launch (and accessible from the interaction dashboard) where candidate interactions can be inspected, edited, assigned to contacts, selected, and committed to the database. A candidate can only be saved once it has at least one Contact.
_Avoid_: Import popup, review dialog

**Unresolved name**:
A name in a Candidate Interaction's comment that cannot be linked with certainty: it fits several Contacts ("Which Daniel?"), or nobody fits it and it can be added as a new Contact. The matcher never guesses; the user answers in the Import Staging Queue.
_Avoid_: Ambiguous match, partial match

**Candidate dismissal**:
An explicit user decision to skip a Candidate Interaction during import. The candidate's fingerprint is persisted so future syncs do not re-suggest it, and no Interaction is created. Distinct from an imported candidate (which creates an Interaction) and a Candidate Interaction Duplicate (a warning flag, not an action).
_Avoid_: Skip, suppress, ignore

**Interaction Fingerprint**:
A deterministic hash of the time tracking record's start timestamp, duration, activity name, and raw comment used for idempotent deduplication.
_Avoid_: Sync hash, record ID

**Candidate Interaction Duplicate**:
A candidate interaction whose timestamp, activity, or participants closely align with a pre-existing logged interaction in the database, flagged with a collision warning in the staging queue rather than being silently dropped.
_Avoid_: Collision conflict, duplicate import, redundant entry

**Contact Multi-Select**:
A focused search-and-pick sheet whose search box stays at the top and picked contacts at the bottom. It keeps the query and results after a pick, lists similar and recent contacts first, and adds a typed name as a new Contact in one tap.
_Avoid_: Multi-checkbox list, contact tag picker


