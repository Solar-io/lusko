import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  formatReleaseDate,
  LAST_SEEN_VERSION_KEY,
  parseChangelog,
  readLastSeenVersion,
  releasesSinceLastSeen,
  whatsNewLead,
  writeLastSeenVersion,
} from '../../src/lib/whatsNew'
import type { Release } from '../../src/lib/whatsNew'
import { APP_VERSION, CURRENT_RELEASE, RELEASES } from '../../src/lib/appRelease'

/**
 * What's new: reading the bundled changelog and deciding what the launch
 * popup shows (changelog skill, app-side contract). Expected values are
 * written out by hand.
 */

const release = (version: string, features: string[] = [`Feature in ${version}`], fixes: string[] = []): Release => ({
  version,
  date: '2026-11-02',
  features,
  fixes,
})

/** Newest first, as the release step writes them. */
const HISTORY: Release[] = [
  release('1.3.0'),
  release('1.2.1', [], ['Fix in 1.2.1']),
  release('1.2.0'),
  release('1.1.0'),
  release('1.0.0'),
]

const versions = (list: readonly Release[]) => list.map((item) => item.version)

describe('releasesSinceLastSeen (the launch popup decision)', () => {
  it('first visit: nothing stored shows nothing', () => {
    expect(releasesSinceLastSeen(null, '1.3.0', HISTORY)).toEqual([])
    expect(releasesSinceLastSeen('', '1.3.0', HISTORY)).toEqual([])
    expect(releasesSinceLastSeen('   ', '1.3.0', HISTORY)).toEqual([])
  })

  it('the same version as last time shows nothing', () => {
    expect(releasesSinceLastSeen('1.3.0', '1.3.0', HISTORY)).toEqual([])
    expect(releasesSinceLastSeen('v1.3.0', '1.3.0', HISTORY)).toEqual([])
  })

  it('a new version shows its release', () => {
    expect(versions(releasesSinceLastSeen('1.2.1', '1.3.0', HISTORY))).toEqual(['1.3.0'])
  })

  it('several releases since the last visit: every one of them, newest first, features and fixes kept apart', () => {
    const shown = releasesSinceLastSeen('1.0.0', '1.3.0', HISTORY)
    expect(versions(shown)).toEqual(['1.3.0', '1.2.1', '1.2.0', '1.1.0'])
    expect(shown[1]).toEqual({ version: '1.2.1', date: '2026-11-02', features: [], fixes: ['Fix in 1.2.1'] })
  })

  it('a last-seen version missing from the list is compared, not looked up', () => {
    expect(versions(releasesSinceLastSeen('1.1.5', '1.3.0', HISTORY))).toEqual(['1.3.0', '1.2.1', '1.2.0'])
    expect(versions(releasesSinceLastSeen('0.9.0', '1.1.0', HISTORY))).toEqual(['1.1.0', '1.0.0'])
  })

  it('releases newer than the running build are not shown', () => {
    expect(versions(releasesSinceLastSeen('1.0.0', '1.2.0', HISTORY))).toEqual(['1.2.0', '1.1.0'])
  })

  it('going back to an older build shows nothing', () => {
    expect(releasesSinceLastSeen('1.3.0', '1.2.0', HISTORY)).toEqual([])
  })

  it('a new build with no release notes of its own shows nothing new', () => {
    expect(releasesSinceLastSeen('1.3.0', '1.3.1', HISTORY)).toEqual([])
  })

  it('a stored value that is not a version shows only the running build', () => {
    expect(versions(releasesSinceLastSeen('banana', '1.2.0', HISTORY))).toEqual(['1.2.0'])
    expect(releasesSinceLastSeen('banana', '1.2.2', HISTORY)).toEqual([])
  })

  it('a running version that is not a version shows nothing', () => {
    expect(releasesSinceLastSeen('1.0.0', 'dev', HISTORY)).toEqual([])
  })

  it('malformed or missing changelog data shows nothing and does not throw', () => {
    expect(releasesSinceLastSeen('1.0.0', '1.3.0', parseChangelog(undefined))).toEqual([])
    expect(releasesSinceLastSeen('1.0.0', '1.3.0', parseChangelog('{"releases": ['))).toEqual([])
    expect(releasesSinceLastSeen('1.0.0', '1.3.0', parseChangelog({ releases: 'soon' }))).toEqual([])
  })
})

describe('parseChangelog', () => {
  it('reads the bundled format, newest first', () => {
    const parsed = parseChangelog({
      releases: [
        { version: '1.1.0', date: '2026-11-09', features: ['You can now pick a dark theme.'], fixes: [] },
        { version: '1.0.0', date: '2026-11-02', features: [], fixes: ['Notes no longer vanish on reopen.'] },
      ],
    })
    expect(parsed).toEqual([
      { version: '1.1.0', date: '2026-11-09', features: ['You can now pick a dark theme.'], fixes: [] },
      { version: '1.0.0', date: '2026-11-02', features: [], fixes: ['Notes no longer vanish on reopen.'] },
    ])
  })

  it('anything that is not a changelog is an empty list', () => {
    expect(parseChangelog(null)).toEqual([])
    expect(parseChangelog(42)).toEqual([])
    expect(parseChangelog('{"releases": []}')).toEqual([])
    expect(parseChangelog({})).toEqual([])
    expect(parseChangelog({ releases: null })).toEqual([])
  })

  it('keeps what it can read from a damaged file and drops the rest', () => {
    const parsed = parseChangelog({
      releases: [
        null,
        7,
        { version: 5, features: ['no version string'] },
        { version: 'next', features: ['not a version'] },
        { version: '1.2.0', features: [], fixes: [] },
        { version: '1.1.0', features: 'not a list', fixes: [3, '  Real fix  ', ''] },
        { version: '1.1.0', features: ['a repeat of 1.1.0'] },
        { version: 'v1.0.0', date: 20261102, features: ['Old feature'] },
      ],
    })
    expect(parsed).toEqual([
      { version: '1.1.0', date: '', features: [], fixes: ['Real fix'] },
      { version: '1.0.0', date: '', features: ['Old feature'], fixes: [] },
    ])
  })

  it('a hand-edited file out of order is put back newest first', () => {
    const parsed = parseChangelog({
      releases: [
        { version: '1.2.0', features: ['b'] },
        { version: '1.10.0', features: ['c'] },
        { version: '1.9.3', features: ['a'] },
      ],
    })
    expect(versions(parsed)).toEqual(['1.10.0', '1.9.3', '1.2.0'])
  })
})

describe('wording', () => {
  it('the popup lead says the version, and the count when there is more than one update', () => {
    expect(whatsNewLead('1.0.3', 1)).toBe("You're now on version 1.0.3.")
    expect(whatsNewLead('1.0.5', 3)).toBe("You're now on version 1.0.5. Here are the 3 updates since you last opened JotCalc.")
  })

  it('release dates read as dates in the reader’s locale, and anything else as written', () => {
    expect(formatReleaseDate('2026-11-02', 'en-US')).toBe('November 2, 2026')
    expect(formatReleaseDate('2026-11-02', 'en-GB')).toBe('2 November 2026')
    expect(formatReleaseDate('2026-02-30', 'en-US')).toBe('2026-02-30')
    expect(formatReleaseDate('soon', 'en-US')).toBe('soon')
  })
})

describe('last-seen version storage', () => {
  afterEach(() => {
    vi.restoreAllMocks()
    localStorage.clear()
  })

  it('round-trips under its own key', () => {
    expect(readLastSeenVersion()).toBeNull()
    writeLastSeenVersion('1.4.0')
    expect(localStorage.getItem('jotcalc-last-seen-version')).toBe('1.4.0')
    expect(LAST_SEEN_VERSION_KEY).toBe('jotcalc-last-seen-version')
    expect(readLastSeenVersion()).toBe('1.4.0')
  })

  it('blocked storage reads as nothing stored and never throws', () => {
    vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError')
    })
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError')
    })
    expect(readLastSeenVersion()).toBeNull()
    expect(() => writeLastSeenVersion('1.4.0')).not.toThrow()
  })
})

describe('the bundled changelog', () => {
  it('the build reports package.json’s version, and the changelog has notes for it', () => {
    const pkg = JSON.parse(readFileSync(resolve(__dirname, '../../package.json'), 'utf8')) as { version: string }
    expect(APP_VERSION).toBe(pkg.version)
    expect(APP_VERSION).toMatch(/^\d+\.\d+\.\d+$/)
    expect(RELEASES[0]?.version).toBe(pkg.version)
    expect(CURRENT_RELEASE?.version).toBe(pkg.version)
  })

  it('every release in the file survives parsing (none was malformed)', () => {
    const raw = JSON.parse(readFileSync(resolve(__dirname, '../../src/changelog.json'), 'utf8')) as {
      releases: unknown[]
    }
    expect(RELEASES).toHaveLength(raw.releases.length)
    expect(RELEASES.at(-1)?.version).toBe('1.0.0')
  })
})
