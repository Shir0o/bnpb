import { DurableObject } from 'cloudflare:workers';
import { open, seal, storageKey } from './crypto.js';
import { MAX_PENDING } from './limits.js';

/**
 * One object holds the published snapshot and the queue. Each queued change is
 * its own row, so calls that arrive together cannot overwrite each other.
 */
export class BnpbStore extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.sql = ctx.storage.sql;
    this.sql.exec(`
      CREATE TABLE IF NOT EXISTS snapshot (id INTEGER PRIMARY KEY CHECK (id = 1), body BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS changes (seq INTEGER PRIMARY KEY AUTOINCREMENT, id TEXT NOT NULL UNIQUE, body BLOB NOT NULL);
    `);
  }

  key() {
    return (this.keyPromise ??= storageKey(this.env.BNPB_SYNC_TOKEN));
  }

  /** The published snapshot, or null when there is none this token can open. */
  async snapshot() {
    const [row] = this.sql.exec('SELECT body FROM snapshot').toArray();
    return row ? open(await this.key(), 'snapshot', row.body) : null;
  }

  async publish(contacts) {
    const publishedAt = new Date().toISOString();
    const body = await seal(await this.key(), 'snapshot', { contacts, publishedAt });
    this.sql.exec('INSERT OR REPLACE INTO snapshot (id, body) VALUES (1, ?)', body);
    return publishedAt;
  }

  /** Waiting changes, oldest first. Rows sealed under an old token are dropped. */
  async pending() {
    const key = await this.key();
    const rows = this.sql.exec('SELECT id, body FROM changes ORDER BY seq').toArray();
    const changes = await Promise.all(rows.map((row) => open(key, `change:${row.id}`, row.body)));
    const unreadable = rows.filter((_, i) => changes[i] === null).map((row) => row.id);
    if (unreadable.length) this.remove(unreadable);
    return changes.filter((change) => change !== null);
  }

  /** Queues every change or none. Returns how many are waiting, or null when they don't fit. */
  async enqueue(changes) {
    const key = await this.key();
    const at = new Date().toISOString();
    const rows = await Promise.all(
      changes.map(async (change) => {
        const id = crypto.randomUUID();
        return { id, body: await seal(key, `change:${id}`, { id, at, ...change }) };
      }),
    );
    // Nothing below awaits, so the count and the inserts are one step.
    const waiting = this.sql.exec('SELECT COUNT(*) AS n FROM changes').one().n;
    if (waiting + rows.length > MAX_PENDING) return null;
    this.ctx.storage.transactionSync(() => {
      for (const row of rows) this.sql.exec('INSERT INTO changes (id, body) VALUES (?, ?)', row.id, row.body);
    });
    return waiting + rows.length;
  }

  /** Removes changes by id; returns how many existed. */
  remove(ids) {
    return this.ctx.storage.transactionSync(() => {
      let removed = 0;
      for (const id of ids) removed += this.sql.exec('DELETE FROM changes WHERE id = ? RETURNING id', id).toArray().length;
      return removed;
    });
  }

  erase() {
    this.ctx.storage.transactionSync(() => {
      this.sql.exec('DELETE FROM snapshot');
      this.sql.exec('DELETE FROM changes');
    });
  }
}
