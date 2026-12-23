// Tests for the release gates. Run: node --test scripts/release/test/gates.check.mjs
// (named .check.mjs, not .test.mjs, so vitest does not pick it up). Needs betterleaks on PATH.
// Each test plants a problem in a scratch tree and expects the gate to fail naming it.

import assert from 'node:assert/strict';
import { mkdtempSync, mkdirSync, rmSync, writeFileSync, cpSync, existsSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';

const HERE = dirname(fileURLToPath(import.meta.url));
const RELEASE = join(HERE, '..');
const GATE = join(RELEASE, 'gate');
// built from pieces so this file does not trip the gates it tests
const HOST = `be${'sp'}in`;
const PAT = `ghp_${'R7kQ2mZx9LpV4nB8cT1yW6uHdF3sJ0aGeXoI'}`; // fake GitHub token shape

function scratch(files = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'gate-test-'));
  for (const [path, text] of Object.entries(files)) {
    mkdirSync(dirname(join(dir, path)), { recursive: true });
    writeFileSync(join(dir, path), text);
  }
  return dir;
}
const gate = (name, dir) => spawnSync(process.execPath, [GATE, name, dir], { encoding: 'utf8' });

test('secrets: a planted token fails and is named by rule and line', () => {
  const dir = scratch({ 'src/a.ts': `// x\nconst t = "${PAT}";\n` });
  try {
    const r = gate('secrets', dir);
    assert.equal(r.status, 1, r.stdout + r.stderr);
    assert.match(r.stdout, /src\/a\.ts:2\s+\[github-pat\]/);
    assert.ok(!r.stdout.includes(PAT), 'the secret value must not be printed');
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('secrets: a .gitleaksignore planted in the tree or beside the gate does not suppress a finding', () => {
  const dir = scratch({ 'src/a.ts': `// x\nconst t = "${PAT}";\n` });
  const fingerprints = ['src/a.ts:github-pat:2', `${dir}/src/a.ts:github-pat:2`, `${join(dir, 'src', 'a.ts')}:github-pat:2`].join('\n');
  try {
    for (const plant of [join(RELEASE, 'lib', '.gitleaksignore'), join(RELEASE, '.gitleaksignore'), join(dir, '.gitleaksignore')]) {
      writeFileSync(plant, `${fingerprints}\n`);
      try {
        const r = gate('secrets', dir);
        assert.equal(r.status, 1, `${plant} suppressed the finding: ${r.stdout}${r.stderr}`);
        // the scanner honours an ignore file at the scan root, so that one is refused outright
        assert.match(r.stdout, plant.startsWith(dir) ? /\[suppression-file\]/ : /\[github-pat\]/);
      } finally { rmSync(plant, { force: true }); }
    }
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('secrets: a planted inline allow comment does not suppress a finding', () => {
  const dir = scratch({ 'src/a.ts': `const t = "${PAT}"; // gitleaks:allow\n` });
  try {
    assert.equal(gate('secrets', dir).status, 1);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('private: a planted marker term fails and the value is not printed', () => {
  const dir = scratch({ 'README.md': `The ${HOST} box runs it.\n` });
  try {
    const r = gate('private', dir);
    assert.equal(r.status, 1, r.stdout);
    assert.match(r.stdout, /README\.md\s+\[fleet-host\]/);
    assert.ok(!r.stdout.includes(HOST));
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('private: a planted home path fails', () => {
  const dir = scratch({ 'docs/a.md': `cd /${'Us'}ers/someone/code\n` });
  try {
    const r = gate('private', dir);
    assert.equal(r.status, 1);
    assert.match(r.stdout, /\[home-path\]/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('provenance: a tree cannot certify itself with its own manifest', () => {
  const dir = scratch({
    'assets/new.png': 'not really a png',
    'scripts/release/provenance.json': JSON.stringify({ entries: [{ id: 'self', paths: ['assets/new.png'], source: 's', licence: 'MIT', status: 'ok' }] }),
  });
  try {
    const r = gate('provenance', dir);
    assert.equal(r.status, 1, r.stdout);
    assert.match(r.stdout, /assets\/new\.png\s+\[no-entry\]/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('tree: a private path, a nested .git and an escaping symlink fail', () => {
  const dir = scratch({ 'private/notes.md': 'x\n', 'a/.git/HEAD': 'x\n' });
  try {
    spawnSync('ln', ['-s', '/etc/hosts', join(dir, 'link')]);
    const r = gate('tree', dir);
    assert.equal(r.status, 1);
    for (const rule of ['private-path', 'nested-git', 'symlink']) assert.match(r.stdout, new RegExp(`\\[${rule}\\]`));
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('licences: a shipped package outside the allowlist fails', () => {
  const dir = scratch({
    LICENSE: 'GNU AFFERO GENERAL PUBLIC LICENSE\nVersion 3, 19 November 2007\n',
    NOTICE: 'n\n',
    'package.json': JSON.stringify({ name: 'x', license: 'AGPL-3.0-only' }),
    'package-lock.json': JSON.stringify({ packages: { '': {}, 'node_modules/bad': { version: '1.0.0', license: 'GPL-3.0-only' } } }),
  });
  try {
    const r = gate('licences', dir);
    assert.equal(r.status, 1);
    assert.match(r.stdout, /bad@1\.0\.0 is GPL-3\.0-only/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('the marker list is a private path, so export leaves it out and check-tree rejects it', () => {
  const dir = scratch({ 'scripts/release/private-markers.json': '{}\n' });
  try {
    const r = gate('tree', dir);
    assert.equal(r.status, 1);
    assert.match(r.stdout, /private-markers\.json\s+\[private-path\]/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
  assert.ok(existsSync(join(RELEASE, 'private-markers.json')), 'the marker list stays in the private repo');
});

test('private-paths: bare directory patterns match at any depth, not as a name suffix', async () => {
  const { loadPrivateMatcher } = await import('../lib/globs.mjs');
  const isPrivate = await loadPrivateMatcher(join(RELEASE, 'private-paths.txt'));
  for (const p of ['logs/a.txt', 'x/logs/a.txt', 'a/b/private/n.md', 'private/n.md', 'pkg/debug/x.js', 'debug/x.js', 'a/test-results/r.json', 'a/b/c.log', 'sub/.env.local']) {
    assert.ok(isPrivate(p), `${p} should be private`);
  }
  for (const p of ['src/blogs/a.ts', 'src/deprivate/a.ts', 'src/debugger.ts', 'docs/plans.md', 'sub/docs/plans/x.md', '.env.example']) {
    assert.ok(!isPrivate(p), `${p} should be public`);
  }
});

test('private-paths: a "!" exception never cancels a directory rule', async () => {
  const { loadPrivateMatcher } = await import('../lib/globs.mjs');
  const isPrivate = await loadPrivateMatcher(join(RELEASE, 'private-paths.txt'));
  for (const p of ['private/.env.example', 'logs/x/.env.example', 'a/private/.env.example']) assert.ok(isPrivate(p), `${p} should be private`);
  assert.ok(!isPrivate('.env.example'), 'the root .env.example stays public');
});

test('paths match case-insensitively: Logs/, a different-case private/ and a different-case assistant dir fail', () => {
  const agent = `.C${'l'}aude`;
  const dir = scratch({ 'Logs/a.txt': 'x\n', 'x/PRIVATE/n.md': 'x\n', [`${agent}/x`]: 'x\n', 'Tasks.md': 'x\n' });
  try {
    const t = gate('tree', dir);
    assert.equal(t.status, 1);
    for (const p of ['Logs/a.txt', 'x/PRIVATE/n.md', `${agent}/x`, 'Tasks.md']) assert.ok(t.stdout.includes(`${p}  [private-path]`), `${p} not flagged by tree: ${t.stdout}`);
    const p = gate('private', dir);
    assert.equal(p.status, 1);
    for (const f of [`${agent}/x`, 'Tasks.md']) assert.ok(p.stdout.includes(`${f}  [harness-file]`), `${f} not flagged by private: ${p.stdout}`);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('secrets: the scanner\'s own betterleaks:allow comment does not suppress a finding', () => {
  const dir = scratch({ 'src/a.ts': `const t = "${PAT}"; // betterleaks:allow\n`, 'src/b.ts': `// betterleaks:allow\nconst t = "${PAT}";\n` });
  try {
    const r = gate('secrets', dir);
    assert.equal(r.status, 1, r.stdout + r.stderr);
    assert.match(r.stdout, /src\/a\.ts:1\s+\[github-pat\]/);
    assert.match(r.stdout, /src\/b\.ts:2\s+\[github-pat\]/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('tree: nested logs/, private/ and debug/ directories fail', () => {
  const dir = scratch({ 'a/logs/x.txt': 'x\n', 'b/private/y.md': 'x\n', 'c/d/debug/z.js': 'x\n' });
  try {
    const r = gate('tree', dir);
    assert.equal(r.status, 1);
    for (const p of ['a/logs/x.txt', 'b/private/y.md', 'c/d/debug/z.js']) assert.ok(r.stdout.includes(`${p}  [private-path]`), `${p} not flagged: ${r.stdout}`);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('secrets: a planted token in an .svg and in package-lock.json fails (default allowlists skip nothing)', () => {
  const dir = scratch({
    'public/logo.svg': `<svg xmlns="http://www.w3.org/2000/svg"><!-- ${PAT} --></svg>\n`,
    'package-lock.json': JSON.stringify({ packages: { '': { name: 'x', token: PAT } } }, null, 2),
  });
  try {
    const r = gate('secrets', dir);
    assert.equal(r.status, 1, r.stdout + r.stderr);
    assert.match(r.stdout, /public\/logo\.svg:\d+\s+\[github-pat\]/);
    assert.match(r.stdout, /package-lock\.json:\d+\s+\[github-pat\]/);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('provenance: an unknown binary type (NUL bytes, no known extension) needs an entry', () => {
  const dir = scratch({ 'notes.txt': 'plain text\n' });
  writeFileSync(join(dir, 'blob.dat'), Buffer.from([1, 2, 0, 3, 4]));
  try {
    const r = gate('provenance', dir);
    assert.equal(r.status, 1, r.stdout);
    assert.match(r.stdout, /blob\.dat\s+\[no-entry\]/);
    assert.ok(!r.stdout.includes('notes.txt'));
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
