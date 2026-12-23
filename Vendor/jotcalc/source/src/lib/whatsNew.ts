/**
 * Release notes: reading the bundled changelog (src/changelog.json, written by
 * scripts/release.sh) and deciding what the launch popup shows.
 *
 * Pure functions, no React and no storage access beyond the two guarded
 * helpers at the bottom. A missing or malformed changelog reads as "no
 * releases", never as an error: release notes must not stop the app starting.
 */

export type Release = {
  version: string
  /** YYYY-MM-DD as written by the release step; may be empty */
  date: string
  features: string[]
  fixes: string[]
}

type Semver = readonly [number, number, number]

/** `1.4.0` or `v1.4.0` as three numbers, or null for anything else. */
export function parseVersion(version: string): Semver | null {
  const match = /^v?(\d+)\.(\d+)\.(\d+)$/.exec(version.trim())
  if (!match) return null
  return [Number(match[1]), Number(match[2]), Number(match[3])]
}

function compareSemver(a: Semver, b: Semver): number {
  for (let i = 0; i < 3; i += 1) {
    if (a[i] !== b[i]) return a[i] - b[i]
  }
  return 0
}

/** Negative, zero or positive as `a` is older than, the same as or newer than `b`. Unreadable versions sort oldest. */
export function compareVersions(a: string, b: string): number {
  const left = parseVersion(a)
  const right = parseVersion(b)
  if (!left || !right) return (left ? 1 : 0) - (right ? 1 : 0)
  return compareSemver(left, right)
}

function textList(value: unknown): string[] {
  if (!Array.isArray(value)) return []
  return value.filter((item): item is string => typeof item === 'string' && item.trim() !== '').map((item) => item.trim())
}

/**
 * The releases in a changelog bundle (`{"releases": [...]}`), newest first.
 * A release without a readable version or without any notes is dropped, a
 * repeated version keeps its first entry, and anything that is not a
 * changelog at all gives an empty list.
 */
export function parseChangelog(raw: unknown): Release[] {
  if (!raw || typeof raw !== 'object') return []
  const list = (raw as { releases?: unknown }).releases
  if (!Array.isArray(list)) return []

  const seen = new Set<string>()
  const releases: Release[] = []
  for (const item of list) {
    if (!item || typeof item !== 'object') continue
    const { version, date, features, fixes } = item as Record<string, unknown>
    if (typeof version !== 'string' || !parseVersion(version)) continue
    const key = version.trim().replace(/^v/, '')
    if (seen.has(key)) continue
    const release: Release = {
      version: key,
      date: typeof date === 'string' ? date.trim() : '',
      features: textList(features),
      fixes: textList(fixes),
    }
    if (release.features.length === 0 && release.fixes.length === 0) continue
    seen.add(key)
    releases.push(release)
  }
  // The file is written newest first; sorting keeps a hand edit from reordering history.
  return releases.sort((a, b) => compareVersions(b.version, a.version))
}

/**
 * What the popup shows when the app starts.
 *
 * - Nothing stored (a first visit): nothing. The caller records the version.
 * - The same version as last time: nothing.
 * - Otherwise every release newer than the last-seen version, up to and
 *   including the running one, newest first. A last-seen version that is not
 *   in the list still works: it is compared, not looked up.
 * - A stored value that is not a version: only the running build's release.
 * - Going back to an older build: nothing.
 */
export function releasesSinceLastSeen(
  lastSeen: string | null,
  current: string,
  releases: readonly Release[],
): Release[] {
  if (lastSeen === null || lastSeen.trim() === '') return []
  const running = parseVersion(current)
  if (!running) return []
  const seen = parseVersion(lastSeen)
  if (!seen) return releases.filter((release) => compareVersions(release.version, current) === 0)
  if (compareSemver(seen, running) >= 0) return []
  return releases.filter((release) => {
    const version = parseVersion(release.version)
    return version !== null && compareSemver(version, seen) > 0 && compareSemver(version, running) <= 0
  })
}

/** The popup's opening sentence. */
export function whatsNewLead(current: string, count: number): string {
  const version = `You're now on version ${current}.`
  return count > 1 ? `${version} Here are the ${count} updates since you last opened JotCalc.` : version
}

/** `2026-11-02` as a date in the reader's words (2 November 2026, November 2, 2026, ...). */
export function formatReleaseDate(date: string, locale?: string): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(date)
  if (!match) return date
  // Local midnight, not UTC: a UTC date shows as the day before west of Greenwich.
  const day = new Date(Number(match[1]), Number(match[2]) - 1, Number(match[3]))
  if (Number.isNaN(day.getTime()) || day.getDate() !== Number(match[3])) return date
  try {
    return new Intl.DateTimeFormat(locale, { day: 'numeric', month: 'long', year: 'numeric' }).format(day)
  } catch {
    return date
  }
}

/** localStorage key holding the version the user last opened. */
export const LAST_SEEN_VERSION_KEY = 'jotcalc-last-seen-version'

/** The stored last-seen version, or null when there is none or storage is blocked. */
export function readLastSeenVersion(): string | null {
  try {
    const value = localStorage.getItem(LAST_SEEN_VERSION_KEY)
    return typeof value === 'string' ? value : null
  } catch {
    return null
  }
}

/** Record the running version. Blocked storage is fine: the popup just cannot remember. */
export function writeLastSeenVersion(version: string): void {
  try {
    localStorage.setItem(LAST_SEEN_VERSION_KEY, version)
  } catch {
    // Unpersisted is fine.
  }
}
