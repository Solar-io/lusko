// check-tree: the shape of a release tree.
//   - no path from private-paths.txt (private/, logs/, test output, local env files, ...);
//   - no nested .git directory;
//   - no symlink except a relative one that stays inside the tree and points at a file in it
//     (the root CLAUDE.md -> AGENTS.md link is the one the repo has);
//   - no file over 5 MB (a stray binary or data dump).

import { dirname, join, normalize, posix } from 'node:path';
import { fileURLToPath } from 'node:url';
import { loadPrivateMatcher } from './globs.mjs';
import { treeEntries } from './source.mjs';

export const NAME = 'tree';

const HERE = dirname(fileURLToPath(import.meta.url));
export const PRIVATE_PATHS = join(HERE, '..', 'private-paths.txt');
const MAX_BYTES = 5 * 1024 * 1024;

export async function checkTree(root) {
  const isPrivate = await loadPrivateMatcher(PRIVATE_PATHS);
  const findings = [];
  const entries = [];
  for await (const e of treeEntries(root)) entries.push(e);
  const paths = new Set(entries.filter((e) => !e.symlink && !e.refused).map((e) => e.path));

  for (const e of entries) {
    if (isPrivate(e.path)) findings.push({ path: e.path, rule: 'private-path', detail: 'path is on the private-paths list' });
    if (e.refused === 'nested-git') findings.push({ path: e.path, rule: 'nested-git', detail: 'a git repository inside the tree' });
    if (e.symlink) {
      const resolved = e.target.startsWith('/') ? null : posix.normalize(posix.join(posix.dirname(e.path), normalize(e.target)));
      if (resolved === null || resolved.startsWith('..') || !paths.has(resolved)) {
        findings.push({ path: e.path, rule: 'symlink', detail: 'symlink that is absolute, leaves the tree, or does not point at a file in it' });
      }
    }
    if (e.size > MAX_BYTES) findings.push({ path: e.path, rule: 'large-file', detail: `${(e.size / 1048576).toFixed(1)} MB` });
  }
  return { name: NAME, status: findings.length > 0 ? 'fail' : 'pass', files: entries.length, findings, warnings: [] };
}
