import { parseChangelog } from './whatsNew'
import type { Release } from './whatsNew'

/**
 * The running build's version and its release notes.
 *
 * The version is package.json's, baked in by vite.config.ts. The notes are
 * src/changelog.json, which scripts/release.sh writes in the same commit that
 * bumps the version. The file is globbed rather than imported, so a build
 * without it still starts, with no notes, instead of failing.
 */
const bundled = import.meta.glob<unknown>('../changelog.json', { eager: true, import: 'default' })

export const APP_VERSION: string = typeof __APP_VERSION__ === 'string' ? __APP_VERSION__ : '0.0.0'

export const RELEASES: readonly Release[] = parseChangelog(Object.values(bundled)[0])

/** The release notes of the running build, if the changelog has them. */
export const CURRENT_RELEASE: Release | undefined = RELEASES.find((release) => release.version === APP_VERSION)
