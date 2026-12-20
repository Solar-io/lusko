// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Lusko
//
// Generates icons/icon-{16,32,48,128}.png: a blue disc with a white down arrow, drawn directly
// into a pixel buffer and written as PNG with node's zlib. No dependencies, no third-party art.
// Usage: node make-icons.mjs [outDir]

import { deflateSync } from "node:zlib";
import { mkdirSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const crcTable = Array.from({ length: 256 }, (_, n) => {
  let c = n;
  for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
  return c >>> 0;
});
function crc32(buf) {
  let c = 0xffffffff;
  for (const b of buf) c = crcTable[(c ^ b) & 0xff] ^ (c >>> 8);
  return (c ^ 0xffffffff) >>> 0;
}
function chunk(type, data) {
  const len = Buffer.alloc(4); len.writeUInt32BE(data.length);
  const body = Buffer.concat([Buffer.from(type), data]);
  const crc = Buffer.alloc(4); crc.writeUInt32BE(crc32(body));
  return Buffer.concat([len, body, crc]);
}

// Coverage 0..1 of a pixel by the shape, by 4x4 supersampling.
function shape(x, y, size) {
  const u = x / size, v = y / size;                       // 0..1
  const inDisc = (u - 0.5) ** 2 + (v - 0.5) ** 2 <= 0.47 ** 2;
  if (!inDisc) return null;
  const shaft = u >= 0.42 && u <= 0.58 && v >= 0.22 && v <= 0.55;
  // Head: a triangle from (0.27,0.5) and (0.73,0.5) down to (0.5,0.76).
  const head = v >= 0.5 && v <= 0.76 && Math.abs(u - 0.5) <= (0.76 - v) / 0.26 * 0.23;
  return shaft || head ? "arrow" : "disc";
}

function render(size) {
  const raw = Buffer.alloc((size * 4 + 1) * size);
  const SS = 4;
  for (let y = 0; y < size; y++) {
    raw[y * (size * 4 + 1)] = 0;
    for (let x = 0; x < size; x++) {
      let r = 0, g = 0, b = 0, a = 0;
      for (let sy = 0; sy < SS; sy++) for (let sx = 0; sx < SS; sx++) {
        const s = shape(x + (sx + 0.5) / SS, y + (sy + 0.5) / SS, size);
        if (s === "arrow") { r += 255; g += 255; b += 255; a += 255; }
        else if (s === "disc") { r += 33; g += 118; b += 210; a += 255; }
      }
      const n = SS * SS, o = y * (size * 4 + 1) + 1 + x * 4;
      const alpha = a / n;
      raw[o] = alpha ? Math.round(r / n / alpha * 255) : 0;
      raw[o + 1] = alpha ? Math.round(g / n / alpha * 255) : 0;
      raw[o + 2] = alpha ? Math.round(b / n / alpha * 255) : 0;
      raw[o + 3] = Math.round(alpha);
    }
  }
  const ihdr = Buffer.alloc(13);
  ihdr.writeUInt32BE(size, 0); ihdr.writeUInt32BE(size, 4);
  ihdr[8] = 8; ihdr[9] = 6;                                // 8-bit RGBA
  return Buffer.concat([
    Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
    chunk("IHDR", ihdr), chunk("IDAT", deflateSync(raw)), chunk("IEND", Buffer.alloc(0)),
  ]);
}

const out = process.argv[2] ?? join(dirname(fileURLToPath(import.meta.url)), "icons");
mkdirSync(out, { recursive: true });
for (const size of [16, 32, 48, 128]) writeFileSync(join(out, `icon-${size}.png`), render(size));
console.log(`wrote icons to ${out}`);
