// check-provenance: every binary asset in the tree (images, audio, fonts, archives, wasm) has exactly
// one entry in scripts/release/provenance.json saying where it came from and under what licence.
//
// The manifest lives with the gate, so an export that omits or edits it changes nothing.
// Entry: { id, paths: [glob...], source, licence, status }. Status "ok" is cleared to publish;
// "pending" passes with a loud warning; "open" (unresolved) and "private" (must not be published)
// fail. A binary with no entry, or with two, fails.

import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { globToRegExp } from './globs.mjs';
import { treeEntries } from './source.mjs';

export const NAME = 'provenance';
// The manifest is the gate's own (next to the other gate data), never one found in the tree being
// checked: a tree must not be able to vouch for its own assets.
export const MANIFEST_PATH = join(dirname(fileURLToPath(import.meta.url)), '..', 'provenance.json');
const MANIFEST = 'scripts/release/provenance.json';
export const STATUSES = ['ok', 'pending', 'open', 'private'];
export const BINARY_RE = /\.(png|jpe?g|gif|webp|avif|ico|icns|svg|mp3|ogg|oga|opus|wav|flac|m4a|mp4|webm|mov|woff2?|ttf|otf|wasm|zip|gz|pdf)$/i;

export async function checkProvenance(dir) {
  const findings = [];
  const warnings = [];
  const binaries = [];
  const manifest = JSON.parse(await readFile(MANIFEST_PATH, 'utf8'));
  for await (const e of treeEntries(dir)) {
    if (e.symlink || e.refused) continue;
    // a known binary extension, or any file with a NUL byte (an unknown binary type must not skip the check)
    if (BINARY_RE.test(e.path) || (await e.read()).includes(0)) binaries.push(e.path);
  }
  const done = () => ({ name: NAME, status: findings.length ? 'fail' : 'pass', findings, warnings, files: binaries.length });
  const entries = manifest.entries ?? [];
  const compiled = [];
  for (const e of entries) {
    const problems = [];
    if (!e.id) problems.push('no id');
    if (!Array.isArray(e.paths) || e.paths.length === 0) problems.push('no paths');
    if (!STATUSES.includes(e.status)) problems.push(`status must be one of ${STATUSES.join(', ')}`);
    if (e.status === 'ok' && !(e.source && e.licence)) problems.push('status ok needs a source and a licence');
    if (problems.length) findings.push({ path: MANIFEST, rule: 'bad-entry', detail: `${e.id ?? '(no id)'}: ${problems.join('; ')}` });
    else compiled.push({ entry: e, res: e.paths.map(globToRegExp) });
  }

  const used = new Map();
  for (const f of binaries) {
    const hits = compiled.filter((c) => c.res.some((re) => re.test(f)));
    if (hits.length === 0) findings.push({ path: f, rule: 'no-entry', detail: 'binary asset with no provenance entry' });
    else if (hits.length > 1) findings.push({ path: f, rule: 'several-entries', detail: hits.map((h) => h.entry.id).join(', ') });
    else used.set(hits[0].entry, [...(used.get(hits[0].entry) ?? []), f]);
  }
  for (const [e, files] of used) {
    if (e.status === 'open') findings.push({ path: files[0], rule: 'open-provenance', detail: `${e.id}: ${files.length} file(s) with unresolved provenance` });
    if (e.status === 'private') findings.push({ path: files[0], rule: 'private-asset', detail: `${e.id}: ${files.length} file(s) marked private` });
    if (e.status === 'pending') warnings.push(`${e.id}: ${files.length} file(s) with pending provenance (${files.slice(0, 3).join(', ')})`);
  }
  return done();
}
