#!/usr/bin/env node
// Public copies carry the name solar.io, never the owner's own (solar.io, 2026-12-22).
// Rewrites a staged or checked-out tree in place; the release step runs it on its stage.
import { readdirSync, readFileSync, writeFileSync, realpathSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const FIRST = 'Sa' + 'm', FULL = FIRST + ' Gall' + 'ant';
const PROSE = /\.(md|txt)$|(^|\/)changelog\.json$|(^|\/)changes\//i;

export function scrubText(text, path) {
  let t = text.split(FULL).join('solar.io');
  // Sample people in tests become "Max": same length, and every pair of assertions changes together.
  if (/^Tests\//.test(path)) {
    t = t.replace(new RegExp(`\\b${FIRST}\\b(?!['’]s| Smith|[,:] ?\\d)`, 'g'), (m, i) => (t[i - 1] === '(' ? m : 'Max'))
      .replace(new RegExp(`\\b${FIRST.toLowerCase()}@`, 'g'), 'max@');
  }
  t = t.replace(new RegExp(`\\b${FIRST}(?=['’]s\\b)`, 'g'), 'solar.io');
  t = t.replace(new RegExp(`\\(${FIRST}(?=[,:])`, 'g'), '(solar.io');
  const word = new RegExp(`\\b${FIRST}\\b(?!@)`, 'g');
  if (PROSE.test(path)) return t.replace(word, 'solar.io');
  // In code only comments are rewritten: sample people in test strings are data.
  return t.replace(/^(.*?)((?:\/\/|^\s*#|^\s*\*).*)$/gm, (_, code, comment) => code + comment.replace(word, 'solar.io'));
}

export function scrubTree(dir) {
  let changed = 0;
  const walk = (rel) => {
    for (const d of readdirSync(join(dir, rel), { withFileTypes: true })) {
      const p = rel ? `${rel}/${d.name}` : d.name;
      if (d.name === '.git') continue;
      if (d.isDirectory()) { walk(p); continue; }
      if (!d.isFile()) continue;
      const buf = readFileSync(join(dir, p));
      if (buf.includes(0)) continue;
      const before = buf.toString('utf8');
      const after = scrubText(before, p);
      if (after === before) continue;
      writeFileSync(join(dir, p), after);
      changed++;
    }
  };
  walk('');
  return changed;
}

if (process.argv[1] && realpathSync(process.argv[1]) === realpathSync(fileURLToPath(import.meta.url))) {
  console.log(`scrub-names: ${scrubTree(process.argv[2] ?? '.')} files rewritten`);
}
