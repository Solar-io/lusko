import { spawnSync } from 'node:child_process'
import { copyFileSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join, resolve } from 'node:path'
import { afterEach, beforeEach, describe, expect, it } from 'vitest'

/**
 * scripts/release.sh against a throwaway git repo: the real script, the real
 * changelog tool and real git, nothing of this checkout touched. Each test
 * builds a repo at version 1.0.0 with a one-release changelog.
 */

const SCRIPT = resolve(__dirname, '../../scripts/release.sh')
const TOOL = resolve(__dirname, '../../scripts/changelog-release.py')

let repo = ''

function git(...args: string[]): string {
  const result = spawnSync('git', args, { cwd: repo, encoding: 'utf8' })
  if (result.status !== 0) throw new Error(`git ${args.join(' ')}: ${result.stderr}`)
  return result.stdout.trim()
}

function writeJson(path: string, value: unknown) {
  mkdirSync(resolve(repo, path, '..'), { recursive: true })
  writeFileSync(join(repo, path), `${JSON.stringify(value, null, 2)}\n`)
}

function readJson<T>(path: string): T {
  return JSON.parse(readFileSync(join(repo, path), 'utf8')) as T
}

function release(args: string[] = [], env: Record<string, string> = {}) {
  const result = spawnSync('/bin/bash', [join(repo, 'scripts/release.sh'), ...args], {
    cwd: repo,
    encoding: 'utf8',
    env: { ...process.env, DRY_RUN: '', ...env },
  })
  return { status: result.status, output: `${result.stdout}${result.stderr}` }
}

const entryFiles = () => readdirSync(join(repo, 'changes/unreleased')).sort()

type Changelog = { releases: { version: string; date: string; features: string[]; fixes: string[] }[] }
type Lock = { version: string; packages: { '': { version: string } } }

beforeEach(() => {
  repo = mkdtempSync(join(tmpdir(), 'jotcalc-release-'))
  git('init', '-q', '-b', 'main')
  git('config', 'user.name', 'Release Test')
  git('config', 'user.email', 'release-test@example.invalid')
  git('config', 'core.hooksPath', '/dev/null')
  mkdirSync(join(repo, 'scripts'))
  copyFileSync(SCRIPT, join(repo, 'scripts/release.sh'))
  copyFileSync(TOOL, join(repo, 'scripts/changelog-release.py'))
  writeJson('package.json', { name: 'jotcalc', private: true, version: '1.0.0' })
  writeJson('package-lock.json', {
    name: 'jotcalc',
    version: '1.0.0',
    lockfileVersion: 3,
    requires: true,
    packages: { '': { name: 'jotcalc', version: '1.0.0' } },
  })
  writeJson('src/changelog.json', {
    releases: [{ version: '1.0.0', date: '2026-11-02', features: ['First release.'], fixes: [] }],
  })
  mkdirSync(join(repo, 'changes/unreleased'), { recursive: true })
  writeFileSync(join(repo, 'changes/unreleased/.gitkeep'), '')
  git('add', '-A')
  git('commit', '-q', '-m', 'chore: seed')
})

afterEach(() => {
  rmSync(repo, { recursive: true, force: true })
})

function addEntries() {
  writeJson('changes/unreleased/b-export.json', { type: 'feature', text: 'You can now export a sheet as HTML.' })
  writeJson('changes/unreleased/a-pin.json', { type: 'feature', text: 'You can now pin a sheet.' })
  writeJson('changes/unreleased/c-totals.json', { type: 'fix', text: 'Totals no longer skip the last line.' })
  git('add', '-A')
  git('commit', '-q', '-m', 'feat: three changes')
}

describe('scripts/release.sh', () => {
  it('no entries: says so, exits 0 and changes nothing', () => {
    const head = git('rev-parse', 'HEAD')
    const { status, output } = release()
    expect(status).toBe(0)
    expect(output).toContain('nothing to release (version stays 1.0.0)')
    expect(git('rev-parse', 'HEAD')).toBe(head)
    expect(readJson<{ version: string }>('package.json').version).toBe('1.0.0')
    expect(git('status', '--porcelain')).toBe('')
  })

  it('a patch release: bumps both package files, collates features and fixes apart, consumes the entries, one commit', () => {
    addEntries()
    const { status, output } = release()
    expect(status).toBe(0)
    expect(output).toContain('release: v1.0.1 committed')

    expect(readJson<{ version: string }>('package.json').version).toBe('1.0.1')
    const lock = readJson<Lock>('package-lock.json')
    expect([lock.version, lock.packages[''].version]).toEqual(['1.0.1', '1.0.1'])

    const changelog = readJson<Changelog>('src/changelog.json')
    expect(changelog.releases.map((item) => item.version)).toEqual(['1.0.1', '1.0.0'])
    expect(changelog.releases[0].features).toEqual(['You can now pin a sheet.', 'You can now export a sheet as HTML.'])
    expect(changelog.releases[0].fixes).toEqual(['Totals no longer skip the last line.'])
    expect(changelog.releases[0].date).toMatch(/^\d{4}-\d{2}-\d{2}$/)

    expect(entryFiles()).toEqual(['.gitkeep'])
    expect(git('log', '-1', '--format=%s')).toBe('chore(release): v1.0.1')
    expect(git('log', '-1', '--format=%(trailers:key=Signed-off-by,valueonly)')).toBe(
      'Release Test <release-test@example.invalid>',
    )
    expect(git('show', '--name-status', '--format=', 'HEAD').split('\n').sort()).toEqual([
      'D\tchanges/unreleased/a-pin.json',
      'D\tchanges/unreleased/b-export.json',
      'D\tchanges/unreleased/c-totals.json',
      'M\tpackage-lock.json',
      'M\tpackage.json',
      'M\tsrc/changelog.json',
    ])
    expect(git('status', '--porcelain')).toBe('')
  })

  it('minor and major bumps', () => {
    addEntries()
    expect(release(['minor']).status).toBe(0)
    expect(readJson<{ version: string }>('package.json').version).toBe('1.1.0')
    writeJson('changes/unreleased/d.json', { type: 'fix', text: 'Something else works now.' })
    expect(release(['major']).status).toBe(0)
    expect(readJson<{ version: string }>('package.json').version).toBe('2.0.0')
    expect(readJson<Changelog>('src/changelog.json').releases.map((item) => item.version)).toEqual([
      '2.0.0',
      '1.1.0',
      '1.0.0',
    ])
  })

  it('dry run (flag or DRY_RUN=1): prints the plan and changes nothing', () => {
    addEntries()
    const head = git('rev-parse', 'HEAD')
    for (const run of [release(['--dry-run']), release([], { DRY_RUN: '1' })]) {
      expect(run.status).toBe(0)
      expect(run.output).toContain('[DRY_RUN] release: would cut v1.0.1 (patch, from 1.0.0) from 3 entries')
      expect(run.output).toContain("[DRY_RUN] git commit -s -m 'chore(release): v1.0.1'")
    }
    expect(git('rev-parse', 'HEAD')).toBe(head)
    expect(git('status', '--porcelain')).toBe('')
    expect(entryFiles()).toEqual(['.gitkeep', 'a-pin.json', 'b-export.json', 'c-totals.json'])
  })

  it('a malformed entry: refuses, and nothing is changed or committed', () => {
    addEntries()
    writeJson('changes/unreleased/z-bad.json', { type: 'improvement', text: 'Faster.' })
    const head = git('rev-parse', 'HEAD')
    const { status, output } = release()
    expect(status).not.toBe(0)
    expect(output).toContain('"type" must be "feature" or "fix"')
    expect(git('rev-parse', 'HEAD')).toBe(head)
    expect(readJson<{ version: string }>('package.json').version).toBe('1.0.0')
    expect(readJson<Changelog>('src/changelog.json').releases).toHaveLength(1)
    expect(entryFiles()).toEqual(['.gitkeep', 'a-pin.json', 'b-export.json', 'c-totals.json', 'z-bad.json'])
  })

  it('a failed commit puts the version, the changelog and the entries back', () => {
    addEntries()
    const hooks = join(repo, '.reject-hooks')
    mkdirSync(hooks)
    writeFileSync(join(hooks, 'commit-msg'), '#!/bin/sh\necho "rejected by test hook" >&2\nexit 1\n', { mode: 0o755 })
    git('config', 'core.hooksPath', hooks)
    const head = git('rev-parse', 'HEAD')
    const { status, output } = release()
    expect(status).not.toBe(0)
    expect(output).toContain('rejected by test hook')
    expect(output).toContain('release: failed; restoring')
    expect(git('rev-parse', 'HEAD')).toBe(head)
    expect(readJson<{ version: string }>('package.json').version).toBe('1.0.0')
    expect(readJson<Lock>('package-lock.json').version).toBe('1.0.0')
    expect(readJson<Changelog>('src/changelog.json').releases.map((item) => item.version)).toEqual(['1.0.0'])
    expect(entryFiles()).toEqual(['.gitkeep', 'a-pin.json', 'b-export.json', 'c-totals.json'])
    // Only the test's own hooks directory is new; nothing is left staged or modified.
    expect(git('status', '--porcelain')).toBe('?? .reject-hooks/')
  })

  it('refuses when a file it commits has uncommitted edits', () => {
    addEntries()
    writeJson('package.json', { name: 'jotcalc', private: true, version: '1.0.0', description: 'edited by hand' })
    const { status, output } = release()
    expect(status).not.toBe(0)
    expect(output).toContain('refusing: uncommitted changes')
    expect(git('log', '-1', '--format=%s')).toBe('feat: three changes')
    expect(entryFiles()).toEqual(['.gitkeep', 'a-pin.json', 'b-export.json', 'c-totals.json'])
  })
})
