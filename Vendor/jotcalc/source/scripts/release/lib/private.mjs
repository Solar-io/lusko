// check-private: nothing that marks a file as the maintainer's private working tree may appear in
// a public tree.
//
// Three kinds of marker:
//   - pattern markers in file content: home-directory paths, launchd-style service labels, agent
//     config directories, AI co-author and attribution lines. These are generic shapes, not names;
//   - digest markers: host names, internal tool names, the tailnet name, the secret-store project
//     id, internal domains and a personal email, held as SHA-256 digests in private-markers.json so
//     the plaintext is never in the public tree;
//   - harness files by name: LAST_CHAT.md, TASKS.md, PROJECT_STATUS.md, BUGLOG.md and the assistant config directory. AGENTS.md
//     and CLAUDE.md are the public contributor guide for this repo and are allowed.
//
// Digest markers catch accidental leaks, not an adversary: the digests are unsalted SHA-256 of short,
// guessable values, so anyone who can read the repo can test a candidate against them.

import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { treeEntries } from './source.mjs';

export const NAME = 'private';

const HERE = dirname(fileURLToPath(import.meta.url));
export const MARKERS_PATH = join(HERE, '..', 'private-markers.json');

const HARNESS_FILES = new Set(['last_chat.md', 'tasks.md', 'project_status.md', 'buglog.md']); // compared in lower case

// The assistant config directory name, built in two pieces so this file does not match its own pattern.
const AGENT_DIR = `.${'cl'}${'aude'}`;

export const PATTERN_MARKERS = [
  { rule: 'home-path', re: /\/Users\/[A-Za-z0-9._-]+/gi },
  { rule: 'home-path', re: /\/home\/[a-z][a-z0-9_-]*\/(?:software_development|\.config)/gi },
  { rule: 'home-path', re: /~\/(?:software_development|MEGA)\b/gi },
  { rule: 'home-path', re: /\bsoftware_development\//gi },
  { rule: 'service-label', re: /\bcom\.(?:dev|prod)\.[a-z]/gi },
  { rule: 'agent-config', re: new RegExp(`(?:^|[\\s"'\`(/])\\${AGENT_DIR}/`, 'gmi') },
  { rule: 'attribution', re: /co[-_ ]?authored[-_ ]?by:/gi },
  { rule: 'attribution', re: /noreply@anthropic\.com/gi },
  { rule: 'attribution', re: /generated (?:with|by) (?:\[?claude|anthropic)/gi },
];

const MAX_PARTS = 4; // longest run of joined parts tried as one term

// Token extractors. Each yields lowercased candidate strings to hash.
const TOKEN_SHAPES = {
  // a letter/digit run, or runs joined by - . _ ; every contiguous stretch of up to MAX_PARTS parts is a candidate
  *term(text) {
    for (const m of text.matchAll(/[a-z0-9]+(?:[-._][a-z0-9]+)*/g)) {
      const word = m[0];
      if (word.length < 4) continue;
      const parts = word.split(/[-._]/);
      const seps = word.match(/[-._]/g) ?? [];
      for (let i = 0; i < parts.length; i++) {
        let s = parts[i];
        if (s.length >= 4) yield s;
        for (let j = i + 1; j < parts.length && j < i + MAX_PARTS; j++) {
          s += seps[j - 1] + parts[j];
          yield s;
        }
      }
    }
  },
  *uuid(text) {
    for (const m of text.matchAll(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/g)) yield m[0];
  },
  *email(text) {
    for (const m of text.matchAll(/[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}/g)) yield m[0];
  },
};

export async function loadMarkers(path = MARKERS_PATH) {
  const json = JSON.parse(await readFile(path, 'utf8'));
  if (!Array.isArray(json.markers)) throw new Error(`${path}: no markers array`);
  for (const m of json.markers) {
    if (!TOKEN_SHAPES[m.token]) throw new Error(`${path}: unknown token shape ${m.token}`);
    if (!/^[0-9a-f]{64}$/.test(m.sha256)) throw new Error(`${path}: ${m.kind} is not a SHA-256 digest`);
  }
  return json.markers;
}

const sha256 = (s) => createHash('sha256').update(s).digest('hex');

function snippet(text) {
  const t = text.replace(/\s+/g, ' ').trim();
  return t.length > 80 ? `${t.slice(0, 77)}...` : t;
}

/**
 * @param {string} root a directory tree
 * @param {{ markers?: Array<{kind:string, token:string, sha256:string}> }} opts
 */
export async function checkPrivate(root, { markers = null } = {}) {
  const digests = new Map(); // token shape -> Map(digest -> kind)
  for (const m of markers ?? (await loadMarkers())) {
    if (!digests.has(m.token)) digests.set(m.token, new Map());
    digests.get(m.token).set(m.sha256, m.kind);
  }

  const findings = [];
  let files = 0;
  const hashCache = new Map();
  for await (const e of treeEntries(root)) {
    files++;
    if (e.symlink || e.refused) continue; // reported by check-tree
    const base = e.path.split('/').pop();
    const segments = e.path.split('/');
    if (HARNESS_FILES.has(base.toLowerCase()) || segments.some((x) => x.toLowerCase() === AGENT_DIR) || base.toLowerCase().startsWith(`${AGENT_DIR}-skip`)) {
      findings.push({ path: e.path, rule: 'harness-file', detail: 'agent harness file' });
    }

    const text = (await e.read()).toString('latin1');
    for (const { rule, re } of PATTERN_MARKERS) {
      re.lastIndex = 0;
      for (const m of text.matchAll(re)) {
        findings.push({ path: e.path, rule, detail: snippet(m[0]) });
      }
    }

    const lower = text.toLowerCase();
    for (const [token, shape] of Object.entries(TOKEN_SHAPES)) {
      const known = digests.get(token);
      if (!known || known.size === 0) continue;
      const kinds = new Set();
      for (const t of shape(lower)) {
        let h = hashCache.get(t);
        if (h === undefined) {
          h = sha256(t);
          hashCache.set(t, h);
        }
        if (known.has(h)) kinds.add(known.get(h));
      }
      // The value is not printed: it is the private part.
      for (const kind of kinds) findings.push({ path: e.path, rule: kind, detail: 'matches a private marker digest' });
    }
  }

  return { name: NAME, status: findings.length > 0 ? 'fail' : 'pass', files, findings, warnings: [] };
}
