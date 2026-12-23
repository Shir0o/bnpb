# BNPB AI connector

A small MCP server that runs in your own Cloudflare account. It lets Claude or
another AI app look up your BNPB contacts and queue changes, which you review in
BNPB before anything happens.

**It can see** each contact's name, nickname, place and stage.
**It cannot see** notes, interactions, prayers, relationships, email or phone,
or whether a contact has any.

```
BNPB app ── publishes a snapshot ──▶ Worker ◀── reads, queues changes ── AI app
    ▲                                  │
    └──── you review and apply ◀───────┘
```

## Set it up

You need Node 22.19 or newer and a Cloudflare account. The free plan is enough.

1. Deploy, then set two secrets. Make both up with a password manager and keep
   them there.

   ```sh
   cd mcp
   npm ci
   npx wrangler deploy
   npx wrangler secret put MCP_ACCESS_PASSWORD   # 12+ characters
   npx wrangler secret put BNPB_SYNC_TOKEN       # 32+ characters
   ```

   The first deploy creates the storage it needs, may add its ID to
   `wrangler.toml` (you don't have to commit that), and prints the address.
2. In BNPB, open **Settings → AI connector**, enter the address and the sync
   token, and tap **Turn on and publish**.
3. In the AI app, add a custom connector with the address plus `/mcp`, and enter
   the access password when it asks.

## Tools

| Tool | What it does |
| --- | --- |
| `contacts_overview` | Counts by stage and by place, and when BNPB last published. |
| `search_contacts` | Finds contacts by name or nickname, place or stage. |
| `add_contacts` | Queues up to 100 new contacts. |
| `update_contacts` | Queues new names, nicknames, places or stages for up to 100 contacts. |
| `delete_contacts` | Queues up to 100 deletions. |
| `list_pending_changes` | Shows what is waiting for you in BNPB. |
| `cancel_pending_changes` | Takes queued changes back. |

Up to 500 changes can wait at once. A snapshot holds up to 5,000 contacts.

## Security

- The snapshot and the queue are encrypted with a key derived from
  `BNPB_SYNC_TOKEN`. Anyone who controls your Cloudflare account can still read
  them, because the Worker needs that token to answer.
- Changing `BNPB_SYNC_TOKEN` makes what is stored unreadable. Turn the connector
  off and on again in BNPB with the new token.
- Changing `MCP_ACCESS_PASSWORD` stops new connections, not existing ones.
  **Turn off and erase** in BNPB removes the data and disconnects every AI app.
- Password attempts are limited to about 10 a minute per address. Request logs
  are off.

## Develop

`npm test` runs the real Worker locally, including sign-in and storage. For
`npx wrangler dev`, put both secrets in `mcp/.dev.vars`, which Git ignores.
