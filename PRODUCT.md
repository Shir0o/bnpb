# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users
Ministry leaders, mentors, and relational caretakers who maintain intentional personal relationships, spiritual care, prayer requests, and interaction histories. On desktop, users engage in deep relational review, focused prayer diary journaling, interaction staging queue triage, bulk contact management, and analytics review, while mobile serves as the rapid on-the-go capture companion.

## Product Purpose
BNPB is an offline-first, privacy-respecting personal relationship companion and local-first CRM. It helps users intentionally nurture relationships, track interactions, sustain active prayer lists, and maintain relational context without compromising personal confidentiality or relying on unencrypted cloud servers. Success means zero data leaks, effortless recall of relational history, and intentional follow-through on commitments and prayers.

## Positioning
An encrypted, local-first relationship companion that guarantees BNPB itself never sends sensitive personal, ministry, or prayer notes to external cloud servers or surveillance architectures. Unlike commercial CRMs or cloud note tools, BNPB pairs strict AES-256 local database encryption with private, user-controlled peer sync (encrypted Google Drive) and a purely deterministic, on-device feature set — no in-app AI. An optional local MCP server (macOS) lets a user-chosen external MCP client read the Tempo review queue; that client may forward returned data to a cloud model, which BNPB cannot control. An optional AI connector, off by default, publishes only names, nicknames, places and stages to a Cloudflare Worker the user owns, so an AI app can look people up and queue changes the user reviews in BNPB.

## Operating Context
- Desktops (macOS currently, Windows/Linux in roadmap) for deep work sessions: review of imported time-tracking interaction records via the staging queue, multi-column prayer journaling, contact timeline auditing, and analytics exploration.
- Mobile devices (Android/iOS) for quick logging, immediate follow-up notes, and timely notification reminders.
- Synchronized via encrypted Google Drive backups.
- Keyboard-driven workflows, multi-pane navigation, and custom desktop window chrome on desktop form factors.

## Capabilities and Constraints
- **Platform Architecture**: Single Flutter codebase adapting across mobile (Material 3 navigation) and desktop (dedicated desktop shell with persistent sidebar, custom window chrome, and multi-pane views).
- **Security & Encryption**: SQLCipher SQLite database with AES-256 encryption; keys secured in platform KeyStore / Keychain; optional passcode and biometric app lock.
- **Data Synchronization**: Idempotent synchronization through encrypted Google Drive files; deterministic fingerprinting for deduplication and candidate interaction staging.
- **No in-app AI**: Recurring routine detection, follow-up recommendations, and scripture-reference parsing are deterministic on-device rules. The only model integrations are the optional local MCP server (macOS, loopback + per-install token) and the optional AI connector (the user's own Cloudflare Worker; names, nicknames, places and stages only; every change reviewed in the app). BNPB cannot control what the user's MCP client does with returned data.
- **Data Portability**: Full manual exports/imports in CSV, PDF, JSON, and encrypted AES archives with user passphrase; "Securely purge all data" capability.
- **Terminology**: Strict domain naming conventions (Contact, Interaction, Prayer Request, Recurring log pattern, Candidate Interaction, Import Staging Queue) as recorded in CONTEXT.md.

## Brand Commitments
- **Name**: BNPB ("Local-first CRM").
- **Design Language**: Incumbent "Crisp Utility" design token system — high contrast, calm emerald primary greens, clean structural dividers, frosted surfaces, and specialized dark cards for recommendation and insight modules.
- **Tone & Voice**: Respectful, discreet, utilitarian, and privacy-first; no gamified pressure, no dark patterns, and no uninvited telemetry.

## Evidence on Hand
- Full incumbent Flutter codebase: `lib/` (including desktop views in `lib/screens/macos/`).
- Stitch desktop visual specifications and mockups: `stitch_assets/main_window_shell.html`, `stitch_assets/main_window_shell.png`, `stitch_settings.html`, `stitch_assets/prayer_diary/`.
- Domain specifications and ADRs: `CONTEXT.md`, `docs/adr/0001-platform.md` through `0007-multi-provider-ai-and-dynamic-model-catalog.md`.
- Comprehensive test suite and design token verification tests: `test/macos_design_token_usage_test.dart`, `test/design_token_usage_test.dart`.

## Product Principles
1. **Privacy & Offline First**: All relational and prayer data belongs exclusively to the user on their physical hardware; cloud sync is strictly encrypted, user-initiated or user-controlled, and on-device processing is the default expectation. The AI connector is a separate opt-in with a fixed, minimal set of fields.
2. **Form-Factor Ergonomics**: Mobile prioritizes fast capture and glanceable reminders; desktop prioritizes deep reflection, multi-column triage, batch interaction auditing, and focused journaling.
3. **Deterministic Integrity**: Relational patterns, deduplication fingerprints, and import queues operate on clear, deterministic rules rather than opaque heuristics.
4. **Zero Vendor Lock-in**: All contact histories, notes, and prayer records are fully exportable in open and encrypted formats with lossless schema fidelity.

## Accessibility & Inclusion
- Adherence to WCAG 2.2 contrast requirements across both light and dark themes using semantic `ColorScheme` roles.
- Scalable dynamic typography via `fontSizeNotifier` and accessible touch/click targets across both mouse/pointer and touch surfaces.
- Full keyboard navigation and system shortcut support for desktop environments.
