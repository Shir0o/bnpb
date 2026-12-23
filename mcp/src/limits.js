/** Changes that one tool call can queue. */
export const MAX_BATCH = 100;

/** Changes that can wait for the app at once. */
export const MAX_PENDING = 500;

/** One published snapshot. A Durable Object row holds at most 2 MB. */
export const MAX_CONTACTS = 5000;
export const MAX_SNAPSHOT_BYTES = 1_500_000;
