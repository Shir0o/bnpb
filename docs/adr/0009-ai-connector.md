# AI connector on the user's own Cloudflare Worker

How an AI app such as Claude can look up BNPB contacts and suggest changes from
a phone or the web.

- Status: accepted
- Date: 2026-12-23

## Context

The local MCP server only runs on a Mac with BNPB open, and BNPB is mostly used
on Android. A phone cannot accept connections from an AI app, so something in
between has to hold the data the AI app reads.

## Decision

1. The user deploys a small Worker (`mcp/`) in their own Cloudflare account.
   BNPB runs no shared server. The app talks to it with a sync token, and AI
   apps connect with OAuth and a separate access password.
2. The app publishes a snapshot of four fields: name, nickname, place and stage.
   The app reads only those columns, and the Worker drops anything else it is
   sent. Notes, interactions, prayers, relationships, email and phone are out,
   and so is any hint of whether a contact has them.
3. AI apps never write to BNPB. They queue changes, and the app applies the ones
   the user ticks, with its normal soft delete, stage history and reminder
   cleanup.
4. The snapshot and the queue live in one SQLite-backed Durable Object, one row
   per queued change, encrypted with a key derived from the sync token.

## Alternatives considered

- **Workers KV for the data.** The free plan allows 1,000 writes a day, and
  changing a list means reading and rewriting the whole value, so two calls that
  arrive together can lose one. KV only holds the OAuth library's records.
- **End-to-end encryption.** The Worker answers the AI app, so it has to read
  the data. Encryption at rest protects a copy of the storage, not the running
  Worker, and the privacy policy says so.
- **Letting the AI app write directly.** Contacts sync to every device, so a
  wrong bulk edit would spread before anyone saw it.

## Consequences

Contact names now leave the device for users who turn this on, which the app
states before asking for a yes. The published copy is only as fresh as the last
publish. Widening the four fields is a privacy decision: it needs the privacy
policy, the Settings notice and this record to change with it.
