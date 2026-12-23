// Encryption at rest. The key comes from the BNPB_SYNC_TOKEN secret, so a copy
// of the storage alone is unreadable. `label` ties a blob to its place.
const encoder = new TextEncoder();

export async function storageKey(syncToken) {
  const secret = await crypto.subtle.importKey('raw', encoder.encode(syncToken), 'HKDF', false, ['deriveKey']);
  return crypto.subtle.deriveKey(
    { name: 'HKDF', hash: 'SHA-256', salt: encoder.encode('bnpb-mcp'), info: encoder.encode('storage-v1') },
    secret,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt', 'decrypt'],
  );
}

export async function seal(key, label, value) {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const sealed = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv, additionalData: encoder.encode(label) },
    key,
    encoder.encode(JSON.stringify(value)),
  );
  const blob = new Uint8Array(iv.length + sealed.byteLength);
  blob.set(iv);
  blob.set(new Uint8Array(sealed), iv.length);
  return blob.buffer;
}

/** The stored value, or null when this key cannot open it (a rotated token). */
export async function open(key, label, blob) {
  const bytes = new Uint8Array(blob);
  try {
    const plain = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: bytes.slice(0, 12), additionalData: encoder.encode(label) },
      key,
      bytes.slice(12),
    );
    return JSON.parse(new TextDecoder().decode(plain));
  } catch {
    return null;
  }
}
