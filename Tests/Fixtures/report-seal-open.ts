// Opens a Lusko report envelope with libsodium (the pull side's library) and prints the zip's contents as JSON.
// Used by LuskoReportTests; usage: bun report-seal-open.ts <libsodium-wrappers path> <envelope file> <public key hex> <secret key hex>
const [, , libPath, file, pkHex, skHex] = process.argv;
const sodium = (await import(libPath!)).default;
await sodium.ready;
const env = new Uint8Array(await Bun.file(file!).arrayBuffer());
const magic = new TextDecoder().decode(env.subarray(0, 4));
const zip = sodium.crypto_box_seal_open(env.subarray(5), sodium.from_hex(pkHex!), sodium.from_hex(skHex!));
const dv = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
const files: Record<string, string> = {};
// The zip is stored-only: walk the central directory.
const count = dv.getUint16(zip.length - 22 + 10, true);
let p = dv.getUint32(zip.length - 22 + 16, true);
for (let i = 0; i < count; i++) {
  const size = dv.getUint32(p + 24, true);
  const nameLen = dv.getUint16(p + 28, true);
  const extraLen = dv.getUint16(p + 30, true);
  const commentLen = dv.getUint16(p + 32, true);
  const local = dv.getUint32(p + 42, true);
  const name = new TextDecoder().decode(zip.subarray(p + 46, p + 46 + nameLen));
  const start = local + 30 + dv.getUint16(local + 26, true) + dv.getUint16(local + 28, true);
  files[name] = sodium.to_hex(zip.subarray(start, start + size));
  p += 46 + nameLen + extraLen + commentLen;
}
console.log(JSON.stringify({ magic, keyId: env[4], files }));
