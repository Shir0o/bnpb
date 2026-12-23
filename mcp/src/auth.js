export const MIN_SYNC_TOKEN_LENGTH = 32;
export const MIN_PASSWORD_LENGTH = 12;

/** Compares digests, so timing reveals neither content nor length. */
export async function secretMatches(provided, expected) {
  const encoder = new TextEncoder();
  const [a, b] = await Promise.all(
    [provided, expected].map((value) => crypto.subtle.digest('SHA-256', encoder.encode(value))),
  );
  const left = new Uint8Array(a);
  const right = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < left.length; i++) diff |= left[i] ^ right[i];
  return diff === 0;
}

export function isConfigured(env) {
  return (
    (env.BNPB_SYNC_TOKEN ?? '').length >= MIN_SYNC_TOKEN_LENGTH &&
    (env.MCP_ACCESS_PASSWORD ?? '').length >= MIN_PASSWORD_LENGTH
  );
}

/** Whether the request carries `Authorization: Bearer <BNPB_SYNC_TOKEN>`. */
export async function hasSyncToken(request, env) {
  const header = request.headers.get('authorization') ?? '';
  if (!header.startsWith('Bearer ')) return false;
  return secretMatches(header.slice(7), env.BNPB_SYNC_TOKEN);
}
