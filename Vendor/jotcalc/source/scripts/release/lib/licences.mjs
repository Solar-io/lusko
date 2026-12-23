// check-licences: the licence files exist, every package.json declares a licence, and every shipped
// (non-dev) package in the lockfile carries an SPDX licence on the allowlist.
//
// Same allowlist as scripts/check-licenses.mjs (licence-allowlist.json), applied the same way:
// "A OR B" passes when any alternative is allowed, "A AND B" needs every part allowed. This gate
// reads package-lock.json, so it works on an export that has no node_modules.
//
//   - LICENSE at the root holds the AGPL-3.0 text; NOTICE exists and is not empty;
//   - every package.json (not under node_modules) has a non-empty "license" string;
//   - package-lock.json exists, parses, and lists at least one shipped package.

import { readFile } from 'node:fs/promises';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { treeEntries } from './source.mjs';

export const NAME = 'licences';

const HERE = dirname(fileURLToPath(import.meta.url));
export const ALLOWLIST_PATH = join(HERE, '..', 'licence-allowlist.json');

const LICENCE_HEADER = ['GNU AFFERO GENERAL PUBLIC LICENSE', 'Version 3, 19 November 2007'];

export async function loadAllowlist(path = ALLOWLIST_PATH) {
  const json = JSON.parse(await readFile(path, 'utf8'));
  if (!Array.isArray(json.allowedSpdx) || json.allowedSpdx.length === 0) throw new Error(`${path}: no allowedSpdx list`);
  return new Set(json.allowedSpdx);
}

/** True when an SPDX expression passes: any OR alternative allowed, or every AND part allowed. */
export function licenceAllowed(raw, allowed) {
  const ids = String(raw ?? 'UNKNOWN').replace(/[()]/g, '').split(/\s+(?:OR|AND)\s+/);
  return /\sAND\s/.test(String(raw)) ? ids.every((i) => allowed.has(i)) : ids.some((i) => allowed.has(i));
}

/** Package name from a lockfile key such as node_modules/a/node_modules/@scope/b. */
export function packageNameOf(key) {
  const i = key.lastIndexOf('node_modules/');
  return i < 0 ? null : key.slice(i + 'node_modules/'.length);
}

/**
 * @param {string} root a directory tree
 * @param {{ allowed?: Set<string> }} opts
 */
export async function checkLicences(root, { allowed = null } = {}) {
  const spdx = allowed ?? (await loadAllowlist());
  const findings = [];
  let files = 0;
  let license = null;
  let notice = null;
  let lockText = null;
  const packageJsons = [];

  for await (const e of treeEntries(root)) {
    files++;
    if (e.symlink || e.refused) continue; // reported by check-tree
    if (e.path === 'LICENSE') license = await e.read();
    if (e.path === 'NOTICE') notice = await e.read();
    if (e.path === 'package-lock.json') lockText = await e.read();
    const segments = e.path.split('/');
    if (segments[segments.length - 1] === 'package.json' && !segments.includes('node_modules')) {
      packageJsons.push({ path: e.path, text: (await e.read()).toString('utf8') });
    }
  }

  if (license === null) {
    findings.push({ path: 'LICENSE', rule: 'licence-file', detail: 'LICENSE is missing at the root' });
  } else if (!LICENCE_HEADER.every((line) => license.toString('utf8').includes(line))) {
    findings.push({ path: 'LICENSE', rule: 'licence-file', detail: 'LICENSE does not contain the AGPL-3.0 text' });
  }
  if (notice === null) {
    findings.push({ path: 'NOTICE', rule: 'licence-file', detail: 'NOTICE is missing at the root' });
  } else if (notice.length === 0) {
    findings.push({ path: 'NOTICE', rule: 'licence-file', detail: 'NOTICE is empty' });
  }

  for (const { path, text } of packageJsons) {
    let pkg;
    try {
      pkg = JSON.parse(text);
    } catch {
      findings.push({ path, rule: 'package-json', detail: 'package.json does not parse' });
      continue;
    }
    if (typeof pkg.license !== 'string' || pkg.license.trim() === '') {
      findings.push({ path, rule: 'package-licence', detail: 'no "license" field' });
    }
  }

  if (lockText === null) {
    findings.push({ path: 'package-lock.json', rule: 'lockfile', detail: 'package-lock.json is missing, so runtime licences cannot be verified' });
  } else {
    let lock = null;
    try {
      lock = JSON.parse(lockText.toString('utf8'));
    } catch {
      findings.push({ path: 'package-lock.json', rule: 'lockfile', detail: 'package-lock.json does not parse' });
    }
    if (lock) {
      let shipped = 0;
      for (const [key, entry] of Object.entries(lock.packages ?? {})) {
        if (key === '' || entry.dev || entry.link || !key.includes('node_modules/')) continue;
        shipped++;
        if (!licenceAllowed(entry.license, spdx)) {
          findings.push({ path: 'package-lock.json', rule: 'runtime-licence', detail: `${packageNameOf(key)}@${entry.version} is ${entry.license ?? 'unlicensed'}, not on the allowlist` });
        }
      }
      if (shipped === 0) findings.push({ path: 'package-lock.json', rule: 'lockfile', detail: 'no shipped packages found in the lockfile' });
    }
  }

  return { name: NAME, status: findings.length > 0 ? 'fail' : 'pass', files, findings, warnings: [] };
}
