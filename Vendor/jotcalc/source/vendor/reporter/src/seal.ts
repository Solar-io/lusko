// Envelope: "RPT1" + key ID byte + libsodium sealed box of the zip (the report envelope format).
import sodium from 'libsodium-wrappers';

export const MAGIC = new Uint8Array([0x52, 0x50, 0x54, 0x31]); // "RPT1"

export async function sealEnvelope(zip: Uint8Array, publicKeyB64: string, keyId: number): Promise<Uint8Array> {
  if (!Number.isInteger(keyId) || keyId < 1 || keyId > 255) throw new RangeError('key ID must be 1..255');
  await sodium.ready;
  const pk = sodium.from_base64(publicKeyB64, sodium.base64_variants.ORIGINAL);
  if (pk.length !== sodium.crypto_box_PUBLICKEYBYTES) throw new RangeError('public key must be 32 bytes');
  const sealed = sodium.crypto_box_seal(zip, pk);
  const out = new Uint8Array(5 + sealed.length);
  out.set(MAGIC, 0);
  out[4] = keyId;
  out.set(sealed, 5);
  return out;
}

/** Opens an envelope (tests, and the reference for the pull job). Throws if the key pair does not match. */
export async function openEnvelope(envelope: Uint8Array, publicKey: Uint8Array, privateKey: Uint8Array): Promise<{ keyId: number; zip: Uint8Array }> {
  await sodium.ready;
  if (envelope.length < 5 || MAGIC.some((b, i) => envelope[i] !== b)) throw new Error('bad envelope magic');
  const zip = sodium.crypto_box_seal_open(envelope.subarray(5), publicKey, privateKey);
  return { keyId: envelope[4] as number, zip };
}
