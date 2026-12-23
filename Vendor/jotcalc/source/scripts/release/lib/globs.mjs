// Path globs for private-paths.txt and provenance.json. A trailing "/" is a whole directory,
// "*" matches within one path segment, "?" one character, "**" matches across segments. A pattern with no "/"
// matches that name at any depth.

import { readFile } from 'node:fs/promises';

export function globToRegExp(glob) {
  let re = '';
  for (let i = 0; i < glob.length; i++) {
    const c = glob[i];
    if (c === '*' && glob[i + 1] === '*') {
      i++;
      if (glob[i + 1] === '/') {
        re += '(?:.*/)?'; // "**/" is zero or more whole directories
        i++;
      } else re += '.*';
    } else if (c === '*') re += '[^/]*';
    else if (c === '?') re += '[^/]';
    else re += c.replace(/[.+^${}()|[\]\\]/g, '\\$&');
  }
  return new RegExp(`^${re}$`, 'i'); // paths compare case-insensitively: Logs/ is logs/
}

// "name/" (one segment) is that directory at any depth; "a/b/" is rooted; "name" is that file name at any depth.
const compile = (g) => {
  const bare = !g.replace(/\/$/, '').includes('/');
  const rooted = bare ? `**/${g}` : g;
  return globToRegExp(g.endsWith('/') ? `${rooted}**` : rooted);
};

/**
 * Matcher for a list of globs: path -> true when a glob matches. A "!glob" exception cancels a match
 * by a file pattern only; a directory rule ("name/") always wins, so private/.env.example stays private.
 */
export function matcher(globs) {
  const dirs = globs.filter((g) => !g.startsWith('!') && g.endsWith('/')).map(compile);
  const files = globs.filter((g) => !g.startsWith('!') && !g.endsWith('/')).map(compile);
  const no = globs.filter((g) => g.startsWith('!')).map((g) => compile(g.slice(1)));
  return (path) => dirs.some((re) => re.test(path)) || (files.some((re) => re.test(path)) && !no.some((re) => re.test(path)));
}

export function parseGlobList(text) {
  return text.split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'));
}

export async function loadPrivateMatcher(path) {
  return matcher(parseGlobList(await readFile(path, 'utf8')));
}
