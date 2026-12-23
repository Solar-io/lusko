// Request signature (the upload format): lowercase hex HMAC-SHA256(signing_key, app + "\n" + timestamp + "\n" + hex(SHA-256(body))).
// The signing key is 64 hex chars, decoded to 32 raw bytes before use.

const hex = (b: ArrayBuffer | Uint8Array): string => Array.from(b instanceof Uint8Array ? b : new Uint8Array(b), (x) => x.toString(16).padStart(2, '0')).join('');

export function hexToBytes(h: string): Uint8Array {
  if (!/^(?:[0-9a-fA-F]{2})+$/.test(h)) throw new Error('signing key must be hex');
  const out = new Uint8Array(h.length / 2);
  for (let i = 0; i < out.length; i++) out[i] = parseInt(h.slice(i * 2, i * 2 + 2), 16);
  return out;
}

export async function sha256Hex(body: Uint8Array): Promise<string> {
  return hex(await crypto.subtle.digest('SHA-256', body as BufferSource));
}

export async function signUpload(signingKeyHex: string, app: string, timestamp: number, body: Uint8Array): Promise<string> {
  const key = await crypto.subtle.importKey('raw', hexToBytes(signingKeyHex) as BufferSource, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const message = new TextEncoder().encode(`${app}\n${timestamp}\n${await sha256Hex(body)}`);
  return hex(await crypto.subtle.sign('HMAC', key, message));
}
