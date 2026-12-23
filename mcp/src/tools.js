// Tool catalogue and handlers. Handlers read the published snapshot and queue
// changes; only the BNPB app applies them, after the user reviews each one.
import { STAGES, displayName, editableFields } from './contacts.js';
import { MAX_BATCH, MAX_PENDING } from './limits.js';

const REVIEW = 'Nothing changes in BNPB until the user reviews and applies it in BNPB → Settings → AI connector.';

const FIELDS = {
  nickname: { type: 'string' },
  location: { type: 'string', description: 'Place. Reuse a spelling from contacts_overview.' },
  stage: { type: 'string', enum: ['', ...STAGES] },
};

const batch = (items) => ({ type: 'array', minItems: 1, maxItems: MAX_BATCH, items });

const read = { readOnlyHint: true, openWorldHint: false };
const write = { readOnlyHint: false, destructiveHint: false, openWorldHint: false };

export const TOOLS = [
  {
    name: 'contacts_overview',
    description: 'How many contacts BNPB published and when, with counts by stage and by location.',
    inputSchema: { type: 'object', properties: {} },
    annotations: { title: 'BNPB overview', ...read },
  },
  {
    name: 'search_contacts',
    description:
      'Find BNPB contacts by name or nickname, optionally limited to a location or stage. Returns id, name, nickname, location and stage; "no stage" means the user has not set one. The connector holds no notes, interactions, prayers, email or phone, so it cannot tell whether a contact has any.',
    inputSchema: {
      type: 'object',
      properties: {
        query: { type: 'string', description: 'Part of a name; leave out to list everyone.' },
        location: { type: 'string', description: 'Exact location, or an empty string for contacts without one.' },
        stage: { type: 'string', enum: ['', ...STAGES], description: 'An empty string finds contacts without one.' },
        offset: { type: 'integer', minimum: 0, default: 0 },
        limit: { type: 'integer', minimum: 1, maximum: 200, default: 50 },
      },
    },
    annotations: { title: 'Search BNPB contacts', ...read },
  },
  {
    name: 'list_pending_changes',
    description: 'Changes that are queued and still waiting for the user in BNPB.',
    inputSchema: { type: 'object', properties: {} },
    annotations: { title: 'List waiting changes', ...read },
  },
  {
    name: 'add_contacts',
    description: `Queue up to ${MAX_BATCH} new contacts in one call. A name that is already in BNPB or already queued is skipped and reported. ${REVIEW}`,
    inputSchema: {
      type: 'object',
      properties: {
        contacts: batch({ type: 'object', properties: { name: { type: 'string' }, ...FIELDS }, required: ['name'] }),
      },
      required: ['contacts'],
    },
    annotations: { title: 'Queue new contacts', ...write },
  },
  {
    name: 'update_contacts',
    description: `Queue changes to the name, nickname, location or stage of up to ${MAX_BATCH} contacts in one call. Fields left out stay as they are; an empty string clears a nickname, location or stage. ${REVIEW}`,
    inputSchema: {
      type: 'object',
      properties: {
        updates: batch({
          type: 'object',
          properties: { id: { type: 'string' }, name: { type: 'string' }, ...FIELDS },
          required: ['id'],
        }),
      },
      required: ['updates'],
    },
    annotations: { title: 'Queue contact changes', ...write },
  },
  {
    name: 'delete_contacts',
    description: `Queue the deletion of up to ${MAX_BATCH} contacts in one call. ${REVIEW}`,
    inputSchema: {
      type: 'object',
      properties: { ids: batch({ type: 'string' }) },
      required: ['ids'],
    },
    annotations: { title: 'Queue deletions', ...write, destructiveHint: true },
  },
  {
    name: 'cancel_pending_changes',
    description: 'Take queued changes back before the user applies them, by the change ids from list_pending_changes.',
    inputSchema: {
      type: 'object',
      properties: { change_ids: { type: 'array', minItems: 1, maxItems: MAX_PENDING, items: { type: 'string' } } },
      required: ['change_ids'],
    },
    annotations: { title: 'Cancel waiting changes', ...write },
  },
];

const people = (count) => (count === 1 ? '1 contact' : `${count} contacts`);
const changesText = (count) => (count === 1 ? '1 change' : `${count} changes`);
const sameName = (value) => value.toLowerCase();

const contactLine = (contact) =>
  [
    `- ${displayName(contact)}`,
    contact.name && contact.nickname && `nickname ${contact.nickname}`,
    contact.location || 'no location',
    contact.stage || 'no stage',
    `id ${contact.id}`,
  ]
    .filter(Boolean)
    .join(' · ');

const fieldList = (fields) =>
  Object.entries(fields)
    .map(([field, value]) => `${field} → ${value || '(cleared)'}`)
    .join(', ');

function counted(contacts, field, emptyLabel) {
  const counts = new Map();
  for (const contact of contacts) {
    const label = contact[field] || emptyLabel;
    counts.set(label, (counts.get(label) ?? 0) + 1);
  }
  return [...counts]
    .sort((a, b) => b[1] - a[1] || a[0].localeCompare(b[0]))
    .map(([label, count]) => `- ${label}: ${count}`)
    .join('\n');
}

/** Runs one tool call against `store` (the Durable Object stub). */
export async function callTool(store, name, args = {}) {
  if (name === 'cancel_pending_changes') {
    const removed = await store.remove(list(args.change_ids, 'change_ids', MAX_PENDING));
    return `Took back ${changesText(removed)}.`;
  }

  const snapshot = await store.snapshot();
  if (!snapshot) {
    return 'BNPB has not published any contacts. The user can turn the connector on in BNPB → Settings → AI connector.';
  }
  const { contacts, publishedAt } = snapshot;
  const byId = new Map(contacts.map((contact) => [contact.id, contact]));
  const known = (id, where) => {
    const contact = byId.get(id);
    if (!contact) throw new Error(`${where}: no contact with id ${id}. Nothing was queued.`);
    return contact;
  };

  switch (name) {
    case 'contacts_overview':
      return [
        `${people(contacts.length)}, published ${publishedAt}.`,
        `By stage:\n${counted(contacts, 'stage', '(no stage)')}`,
        `By location:\n${counted(contacts, 'location', '(no location)')}`,
      ].join('\n\n');

    case 'search_contacts': {
      const query = String(args.query ?? '').trim().toLowerCase();
      const fits = (contact, field) =>
        args[field] === undefined || contact[field].toLowerCase() === String(args[field]).trim().toLowerCase();
      const matches = contacts
        .filter((contact) => `${contact.name} ${contact.nickname}`.toLowerCase().includes(query))
        .filter((contact) => fits(contact, 'location') && fits(contact, 'stage'))
        .sort((a, b) => displayName(a).localeCompare(displayName(b)));
      const offset = Math.max(0, Math.trunc(Number(args.offset)) || 0);
      const limit = Math.min(200, Math.max(1, Math.trunc(Number(args.limit)) || 50));
      const page = matches.slice(offset, offset + limit);
      const heading = `${people(matches.length)} matched, published ${publishedAt}.`;
      if (!page.length) return heading;
      const more = offset + page.length < matches.length ? `\n\nMore: use offset ${offset + page.length}.` : '';
      return `${heading}\n\n${page.map(contactLine).join('\n')}${more}`;
    }

    case 'list_pending_changes': {
      const pending = await store.pending();
      if (!pending.length) return 'No changes are waiting in BNPB.';
      const lines = pending.map((change) => {
        const who = change.contactId ? displayName(byId.get(change.contactId) ?? { name: `contact ${change.contactId}` }) : '';
        const what =
          change.op === 'add'
            ? `add ${fieldList(change.contact)}`
            : change.op === 'update'
              ? `change ${who}: ${fieldList(change.changes)}`
              : `delete ${who}`;
        return `- ${what} · change id ${change.id}`;
      });
      return `${changesText(pending.length)} waiting in BNPB:\n\n${lines.join('\n')}`;
    }

    case 'add_contacts': {
      const taken = new Set(contacts.map((contact) => sameName(displayName(contact))));
      for (const change of await store.pending()) if (change.op === 'add') taken.add(sameName(change.contact.name));
      const skipped = [];
      const additions = [];
      list(args.contacts, 'contacts').forEach((input, index) => {
        const contact = editableFields(input, `Contact ${index + 1}`);
        if (!contact.name) throw new Error(`Contact ${index + 1}: a name is required. Nothing was queued.`);
        if (taken.has(sameName(contact.name))) return skipped.push(contact.name);
        taken.add(sameName(contact.name));
        additions.push({ op: 'add', contact });
      });
      const note = skipped.length ? ` Skipped, already in BNPB or queued: ${skipped.join(', ')}.` : '';
      if (!additions.length) return `Queued nothing.${note}`;
      return (await enqueue(store, additions)) + note;
    }

    case 'update_contacts': {
      const updates = list(args.updates, 'updates').map((input, index) => {
        const where = `Update ${index + 1}`;
        const contact = known(input?.id, where);
        const changes = editableFields(input, where);
        for (const field of Object.keys(changes)) if (changes[field] === contact[field]) delete changes[field];
        return { op: 'update', contactId: contact.id, changes };
      });
      const real = updates.filter((update) => Object.keys(update.changes).length);
      if (!real.length) return 'Queued nothing: BNPB already has those values.';
      return enqueue(store, real);
    }

    case 'delete_contacts': {
      const ids = [...new Set(list(args.ids, 'ids'))];
      return enqueue(store, ids.map((id, index) => ({ op: 'delete', contactId: known(id, `Id ${index + 1}`).id })));
    }

    default:
      throw new Error(`Unknown tool: ${name}`);
  }
}

function list(value, name, max = MAX_BATCH) {
  if (!Array.isArray(value) || !value.length || value.length > max) {
    throw new Error(`${name} must be a list of 1 to ${max}.`);
  }
  return value;
}

async function enqueue(store, changes) {
  const waiting = await store.enqueue(changes);
  if (waiting === null) {
    throw new Error(`Nothing was queued: BNPB keeps at most ${MAX_PENDING} waiting changes. The user can apply or discard some first.`);
  }
  return `Queued ${changesText(changes.length)}; ${waiting} waiting. ${REVIEW}`;
}
