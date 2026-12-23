// The BNPB app's side, behind BNPB_SYNC_TOKEN. AI apps never reach these.
//   PUT    /sync         replace the published snapshot
//   DELETE /sync         erase the snapshot and the queue, and disconnect every AI app
//   GET    /changes      the waiting changes
//   POST   /changes/ack  remove changes the user applied or discarded
import { hasSyncToken } from './auth.js';
import { OWNER } from './consent.js';
import { publishedContact } from './contacts.js';
import { MAX_CONTACTS, MAX_SNAPSHOT_BYTES } from './limits.js';

export async function handleSync(request, env, store) {
  if (!(await hasSyncToken(request, env))) return json({ error: 'The sync token was not accepted.' }, 401);

  const route = `${request.method} ${new URL(request.url).pathname}`;
  switch (route) {
    case 'PUT /sync': {
      const raw = (await body(request))?.contacts;
      if (!Array.isArray(raw)) return json({ error: 'Expected { contacts: [...] }.' }, 400);
      const contacts = raw.map(publishedContact);
      if (contacts.includes(null)) return json({ error: 'Every contact needs an id.' }, 400);
      const size = new TextEncoder().encode(JSON.stringify(contacts)).length;
      if (contacts.length > MAX_CONTACTS || size > MAX_SNAPSHOT_BYTES) {
        return json({ error: `The connector holds at most ${MAX_CONTACTS} contacts.` }, 413);
      }
      return json({ contacts: contacts.length, publishedAt: await store.publish(contacts) });
    }
    case 'DELETE /sync':
      await store.erase();
      return json({ erased: true, disconnected: await revokeGrants(env.OAUTH_PROVIDER) });
    case 'GET /changes':
      return json({ changes: await store.pending() });
    case 'POST /changes/ack': {
      const ids = (await body(request))?.ids;
      if (!Array.isArray(ids) || ids.some((id) => typeof id !== 'string')) {
        return json({ error: 'Expected { ids: [...] }.' }, 400);
      }
      return json({ removed: await store.remove(ids) });
    }
    default:
      return json({ error: 'Not found.' }, 404);
  }
}

async function revokeGrants(helpers) {
  // Listed in full before revoking: KV can keep listing a grant for a while
  // after it is gone, so listing again until none are left might not end.
  const ids = [];
  let cursor;
  do {
    const page = await helpers.listUserGrants(OWNER, { cursor });
    ids.push(...page.items.map((grant) => grant.id));
    cursor = page.cursor;
  } while (cursor);
  for (const id of ids) await helpers.revokeGrant(id, OWNER);
  return ids.length;
}

async function body(request) {
  try {
    return await request.json();
  } catch {
    return null;
  }
}

const json = (value, status = 200) => Response.json(value, { status, headers: { 'cache-control': 'no-store' } });
