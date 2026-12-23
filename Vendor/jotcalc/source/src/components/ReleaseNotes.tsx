import { useId } from 'react'
import { formatReleaseDate } from '../lib/whatsNew'
import type { Release } from '../lib/whatsNew'

type ReleaseNotesProps = {
  /** Newest first */
  releases: readonly Release[]
  /** The running build, tagged in the list */
  currentVersion: string
}

/**
 * Release notes, newest first: each release is its version and date over two
 * ruled lists, "New features" and "Bug fixes". An empty list is left out.
 * Shared by Settings > What's new and the launch popup.
 */
export function ReleaseNotes({ releases, currentVersion }: ReleaseNotesProps) {
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language
  if (releases.length === 0) {
    return <p className="release-empty">No release notes yet.</p>
  }
  return (
    <div className="release-notes">
      {releases.map((release) => (
        <ReleaseEntry
          key={release.version}
          release={release}
          current={release.version === currentVersion}
          locale={locale}
        />
      ))}
    </div>
  )
}

function ReleaseEntry({ release, current, locale }: { release: Release; current: boolean; locale?: string }) {
  const id = useId()
  return (
    <section className="release" aria-labelledby={id}>
      <div className="release-head">
        <h3 className="release-version" id={id}>
          Version {release.version}
        </h3>
        {current && <span className="release-tag">This version</span>}
        {release.date && (
          <time className="release-date" dateTime={release.date}>
            {formatReleaseDate(release.date, locale)}
          </time>
        )}
      </div>
      <ReleaseGroup title="New features" items={release.features} />
      <ReleaseGroup title="Bug fixes" items={release.fixes} />
    </section>
  )
}

function ReleaseGroup({ title, items }: { title: string; items: readonly string[] }) {
  const id = useId()
  if (items.length === 0) return null
  return (
    <div className="release-group">
      <h4 className="release-group-label" id={id}>
        {title}
      </h4>
      <ul className="release-items" aria-labelledby={id}>
        {items.map((item, index) => (
          <li key={`${index}:${item}`} className="release-item">
            {item}
          </li>
        ))}
      </ul>
    </div>
  )
}
