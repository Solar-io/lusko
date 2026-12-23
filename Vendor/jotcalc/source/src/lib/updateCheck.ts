import { compareVersions, parseVersion } from './whatsNew'

/** How often the open app looks for a new version. */
export const UPDATE_CHECK_INTERVAL_MS = 4 * 60 * 60 * 1000

/** Coming back to the app checks again only if the last check is older than this. */
export const UPDATE_CHECK_RETURN_MIN_GAP_MS = 30 * 60 * 1000

/**
 * The latest published version, read from the `version.json` the build writes
 * next to index.html. Relative to `baseUrl`, so it works at a root and under a
 * subpath. Never cached: `no-store` plus a changing query. Anything unusual
 * (offline, an error status, a page that is not the file) gives null.
 */
export async function fetchLatestVersion(baseUrl: string, now: number = Date.now()): Promise<string | null> {
  try {
    const response = await fetch(`${baseUrl}version.json?t=${now}`, { cache: 'no-store' })
    if (!response.ok) return null
    const body: unknown = await response.json()
    const version = (body as { version?: unknown } | null)?.version
    return typeof version === 'string' && parseVersion(version) ? version : null
  } catch {
    return null
  }
}

/** True when `latest` is a readable version newer than the running one. */
export function isNewerVersion(latest: string | null, running: string): boolean {
  return latest !== null && parseVersion(running) !== null && compareVersions(latest, running) > 0
}
