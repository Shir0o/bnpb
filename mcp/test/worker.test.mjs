// Runs the real Worker in workerd: OAuth, MCP, the sync endpoints and storage.
import assert from 'node:assert/strict';
import { createHash, randomBytes } from 'node:crypto';
import { after, before, beforeEach, test } from 'node:test';
import { createTestHarness } from 'wrangler';
import { open, seal, storageKey } from '../src/crypto.js';

let ORIGIN;
const PASSWORD = 'correct horse battery';
const TOKEN = 'test-sync-token-0123456789-0123456789';
const REDIRECT = 'https://claude.ai/api/mcp/auth_callback';

const server = createTestHarness({
  root: new URL('..', import.meta.url).pathname,
  workers: [
    { configPath: './wrangler.toml', secrets: { MCP_ACCESS_PASSWORD: PASSWORD, BNPB_SYNC_TOKEN: TOKEN } },
  ],
});

const ada = { id: 'a1', name: 'Ada Example', nickname: 'Addy', location: 'Springfield', stage: 'Regular contact' };
const ben = { id: 'b2', name: 'Ben Sample', nickname: '', location: '', stage: '' };

const call = (path, init) => server.fetch(`${ORIGIN}${path}`, { redirect: 'manual', ...init });

const app = (method, path, body, token = TOKEN) =>
  call(path, {
    method,
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: body && JSON.stringify(body),
  });

const publish = (contacts = [ada, ben]) => app('PUT', '/sync', { contacts });
const changes = async () => (await (await app('GET', '/changes')).json()).changes;

async function authorizeUrl() {
  const registered = await call('/register', {
    method: 'POST',
    headers: { 'content-type': 'application/json' },
    body: JSON.stringify({ client_name: 'Claude', redirect_uris: [REDIRECT], token_endpoint_auth_method: 'none' }),
  });
  const { client_id } = await registered.json();
  const verifier = randomBytes(32).toString('base64url');
  const query = new URLSearchParams({
    response_type: 'code',
    client_id,
    redirect_uri: REDIRECT,
    scope: 'contacts',
    state: 's',
    resource: `${ORIGIN}/mcp`,
    code_challenge: createHash('sha256').update(verifier).digest('base64url'),
    code_challenge_method: 'S256',
  });
  return { url: `/authorize?${query}`, client_id, verifier };
}

async function submitPassword(url, password, ip = '203.0.113.1') {
  const page = await call(url);
  const handle = /name="handle" value="([^"]+)"/.exec(await page.text())[1];
  return call(url, {
    method: 'POST',
    headers: {
      origin: ORIGIN,
      'content-type': 'application/x-www-form-urlencoded',
      cookie: page.headers.getSetCookie().map((cookie) => cookie.split(';')[0]).join('; '),
      'cf-connecting-ip': ip,
    },
    body: new URLSearchParams({ handle, password }).toString(),
  });
}

async function connect() {
  const { url, client_id, verifier } = await authorizeUrl();
  const approved = await submitPassword(url, PASSWORD);
  assert.equal(approved.status, 302);
  const code = new URL(approved.headers.get('location')).searchParams.get('code');
  const token = await call('/token', {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'authorization_code',
      code,
      client_id,
      redirect_uri: REDIRECT,
      code_verifier: verifier,
    }).toString(),
  });
  return (await token.json()).access_token;
}

const rpc = (access, method, params) =>
  call('/mcp', {
    method: 'POST',
    headers: {
      authorization: `Bearer ${access}`,
      'content-type': 'application/json',
      accept: 'application/json, text/event-stream',
    },
    body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }),
  });

let access;
async function tool(name, args) {
  const { result } = await (await rpc(access, 'tools/call', { name, arguments: args })).json();
  return { text: result.content[0].text, failed: result.isError === true };
}

before(async () => {
  ORIGIN = `http://localhost:${(await server.listen()).url.port}`;
  access = await connect();
});
after(() => server.close());
beforeEach(async () => {
  const waiting = await changes();
  if (waiting.length) await app('POST', '/changes/ack', { ids: waiting.map((change) => change.id) });
  await publish();
});

test('MCP needs a token, and the app endpoints need the sync token', async () => {
  assert.equal((await rpc('nope', 'tools/list')).status, 401);
  for (const [method, path] of [['PUT', '/sync'], ['DELETE', '/sync'], ['GET', '/changes'], ['POST', '/changes/ack']]) {
    assert.equal((await app(method, path, method === 'GET' ? undefined : {}, 'wrong')).status, 401, `${method} ${path}`);
    assert.equal((await app(method, path, method === 'GET' ? undefined : {}, access)).status, 401, `${method} ${path} as an AI app`);
  }
});

test('plain http is refused', async () => {
  assert.equal((await server.fetch('http://bnpb-mcp.example.com/sync')).status, 403);
});

test('a wrong password is refused, and guessing is rate limited', async () => {
  const { url } = await authorizeUrl();
  const statuses = [];
  for (let i = 0; i < 11; i++) statuses.push((await submitPassword(url, 'wrong', '203.0.113.9')).status);
  assert.equal(statuses[0], 401);
  assert.equal(statuses.at(-1), 429);
});

test('the consent page names the app and cannot be framed', async () => {
  const page = await call((await authorizeUrl()).url);
  assert.equal(page.status, 200);
  assert.match(page.headers.get('content-security-policy') ?? '', /frame-ancestors 'none'/);
  assert.match(await page.text(), /Connect claude\.ai to BNPB/);
});

test('only names, place and stage are kept, whatever is sent', async () => {
  await publish([{ ...ada, notes: 'secret-note', email: 'x@example.com', phone: '555', interactions: [{ summary: 'secret-visit' }] }]);
  const seen = await Promise.all([tool('search_contacts', {}), tool('contacts_overview', {})]);
  for (const { text } of seen) assert.doesNotMatch(text, /secret|x@example|555/);
  assert.match(seen[0].text, /Ada Example · nickname Addy · Springfield · Regular contact · id a1/);
});

test('search filters by name, nickname, location and stage, and pages', async () => {
  assert.match((await tool('search_contacts', { query: 'addy' })).text, /^1 contact matched/);
  assert.match((await tool('search_contacts', { location: 'springfield' })).text, /Ada/);
  const unset = (await tool('search_contacts', { location: '', stage: '' })).text;
  assert.match(unset, /Ben Sample/);
  assert.doesNotMatch(unset, /Ada/);
  const first = (await tool('search_contacts', { limit: 1 })).text;
  assert.match(first, /2 contacts matched/);
  assert.match(first, /use offset 1/);
});

test('changes are queued, listed for the app, and removed once acknowledged', async () => {
  await tool('add_contacts', { contacts: [{ name: ' Cy   Newton ', stage: 'group meeting', location: 'Springfield' }] });
  await tool('update_contacts', { updates: [{ id: 'a1', nickname: '', stage: 'Laboring', name: 'Ada Example' }] });
  await tool('delete_contacts', { ids: ['b2', 'b2'] });

  const waiting = await changes();
  assert.deepEqual(
    waiting.map(({ id, at, ...change }) => change),
    [
      { op: 'add', contact: { name: 'Cy Newton', location: 'Springfield', stage: 'Group meeting' } },
      { op: 'update', contactId: 'a1', changes: { nickname: '', stage: 'Laboring' } },
      { op: 'delete', contactId: 'b2' },
    ],
  );
  const listed = (await tool('list_pending_changes', {})).text;
  assert.match(listed, /add name → Cy Newton/);
  assert.match(listed, /change Ada Example: nickname → \(cleared\), stage → Laboring/);
  assert.match(listed, /delete Ben Sample/);

  assert.match((await tool('cancel_pending_changes', { change_ids: [waiting[2].id] })).text, /1 change\b/);
  assert.deepEqual(await (await app('POST', '/changes/ack', { ids: [waiting[0].id, 'gone'] })).json(), { removed: 1 });
  assert.deepEqual((await changes()).map((change) => change.id), [waiting[1].id]);
});

test('calls that arrive together all stay queued', async () => {
  const names = Array.from({ length: 20 }, (_, i) => `Person ${i}`);
  await Promise.all(names.map((name) => tool('add_contacts', { contacts: [{ name }] })));
  assert.deepEqual((await changes()).map((change) => change.contact.name).sort(), names.sort());
});

test('names already in BNPB or already queued are skipped', async () => {
  const { text } = await tool('add_contacts', { contacts: [{ name: 'ada example' }, { name: 'Dee' }, { name: 'dee' }] });
  assert.match(text, /Queued 1 change/);
  assert.match(text, /Skipped, already in BNPB or queued: ada example, dee/);
  assert.match((await tool('add_contacts', { contacts: [{ name: 'DEE' }] })).text, /^Queued nothing/);
});

test('a bad item queues nothing from its call', async () => {
  const bad = [
    ['add_contacts', { contacts: [{ name: 'Eve' }, { name: ' ' }] }],
    ['add_contacts', { contacts: [{ name: 'Eve', stage: 'Best friend' }] }],
    ['add_contacts', { contacts: [{ name: 'x'.repeat(201) }] }],
    ['add_contacts', { contacts: Array.from({ length: 101 }, (_, i) => ({ name: `P${i}` })) }],
    ['update_contacts', { updates: [{ id: 'a1', stage: 'Laboring' }, { id: 'nobody', stage: 'Laboring' }] }],
    ['delete_contacts', { ids: ['a1', 'nobody'] }],
    ['delete_contacts', { ids: [] }],
    ['read_notes', {}],
  ];
  for (const [name, args] of bad) assert.equal((await tool(name, args)).failed, true, `${name} ${JSON.stringify(args).slice(0, 60)}`);
  assert.deepEqual(await changes(), []);
});

test('the queue is capped, all or nothing', async () => {
  const batch = (start, size) => ({ contacts: Array.from({ length: size }, (_, i) => ({ name: `Cap ${start + i}` })) });
  for (let i = 0; i < 4; i++) await tool('add_contacts', batch(i * 100, 100));
  await tool('add_contacts', batch(400, 60));
  assert.equal((await tool('add_contacts', batch(600, 41))).failed, true);
  assert.equal((await changes()).length, 460);
});

test('a full-size snapshot fits, and one past the limit is refused', async () => {
  const many = (count) =>
    Array.from({ length: count }, (_, i) => ({ ...ada, id: randomBytes(18).toString('hex'), name: `Contact Number ${i}` }));
  assert.equal((await publish(many(5000))).status, 200);
  assert.match((await tool('contacts_overview', {})).text, /^5000 contacts/);
  assert.equal((await publish(many(5001))).status, 413);
  assert.equal((await app('PUT', '/sync', { contacts: [{ name: 'No id' }] })).status, 400);
  assert.equal((await app('PUT', '/sync', { people: [] })).status, 400);
});

test('what is stored is unreadable without the token', async () => {
  const sealed = await seal(await storageKey(TOKEN), 'snapshot', { contacts: [ada] });
  assert.doesNotMatch(Buffer.from(sealed).toString('latin1'), /Ada|Springfield/);
  assert.deepEqual(await open(await storageKey(TOKEN), 'snapshot', sealed), { contacts: [ada] });
  assert.equal(await open(await storageKey(`${TOKEN}-rotated`), 'snapshot', sealed), null);
  assert.equal(await open(await storageKey(TOKEN), 'change:1', sealed), null);
});

test('nothing personal is logged', async () => {
  await tool('search_contacts', { query: 'ada' });
  await tool('delete_contacts', { ids: ['nobody'] });
  assert.doesNotMatch(JSON.stringify(server.getLogs()), /\bada\b|springfield|nobody/i);
});

// Last: it disconnects every client.
test('turning the connector off erases everything and disconnects AI apps', async () => {
  await tool('delete_contacts', { ids: ['a1'] });
  const off = await (await app('DELETE', '/sync')).json();
  assert.equal(off.erased, true);
  assert.ok(off.disconnected >= 1);
  assert.deepEqual(await changes(), []);
  assert.equal((await rpc(access, 'tools/list')).status, 401);

  access = await connect();
  assert.match((await tool('search_contacts', {})).text, /has not published any contacts/);
  assert.match((await tool('add_contacts', { contacts: [{ name: 'Zed' }] })).text, /has not published/);
  assert.deepEqual(await changes(), []);
});
