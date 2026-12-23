// File source for the release gates.
//
// treeEntries(dir): every file under a directory. The root's .git is git metadata and is skipped.
// A .git anywhere below the root is a repository inside the tree: it is yielded as a refused entry
// (refused: 'nested-git') and not descended into, so the gates can report it. Symlinks are yielded
// with symlink: true (and their target), so a check can refuse them. Nothing is filtered by
// .gitignore: a release tree is what is on disk, and the gates judge all of it.
//
// Entry shape: { path, size, symlink, target, refused, read() }. Consumers must skip symlink and
// refused entries before reading them (read throws).

import { readdir, readFile, readlink, stat } from 'node:fs/promises';
import { join, resolve } from 'node:path';

function unreadable(path, extra) {
  const fail = () => {
    throw new Error(`entry has no content to read: ${path}`);
  };
  return { path, size: 0, symlink: false, target: null, refused: null, read: fail, ...extra };
}

/** Every file under `dir` (sorted, depth-first). */
export async function* treeEntries(dir) {
  const base = resolve(dir);
  if (!(await stat(base)).isDirectory()) throw new Error(`not a directory: ${dir}`);
  const pending = [''];
  while (pending.length > 0) {
    const rel = pending.pop();
    const dirents = (await readdir(rel ? join(base, rel) : base, { withFileTypes: true }))
      .sort((a, b) => (a.name < b.name ? -1 : a.name > b.name ? 1 : 0));
    for (const d of dirents) {
      const path = rel ? `${rel}/${d.name}` : d.name;
      if (d.name === '.git') {
        if (rel !== '') yield unreadable(path, { refused: 'nested-git' });
        continue;
      }
      if (d.isSymbolicLink()) yield unreadable(path, { symlink: true, target: await readlink(join(base, path)) });
      else if (d.isDirectory()) pending.push(path);
      else if (d.isFile()) {
        const abs = join(base, path);
        yield { path, size: (await stat(abs)).size, symlink: false, target: null, refused: null, read: () => readFile(abs) };
      }
    }
  }
}
