/**
 * Wording for the Data section of the Settings dialog (G4, G5; Settings
 * artboard). Pure, so every state is pinned by tests/unit/settingsText.spec.ts.
 */

const MINUTE = 60_000
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR

const plural = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/** "6 sheets saved on this device" (the artboard's line), singular for one. */
export function sheetCountLabel(count: number): string {
  if (count <= 0) return 'No sheets saved on this device yet'
  return `${plural(count, 'sheet', 'sheets')} saved on this device`
}

/**
 * Spelled-out age for sentences: "just now", "1 minute ago", "14 minutes ago",
 * "3 hours ago", "2 days ago". (The status bar uses the short `formatAgo`.)
 */
export function formatAgoLong(timestamp: number, now: number): string {
  const age = now - timestamp
  // Also catches a clock that moved backwards (a negative age).
  if (age < MINUTE) return 'just now'
  if (age < HOUR) return `${plural(Math.floor(age / MINUTE), 'minute', 'minutes')} ago`
  if (age < DAY) return `${plural(Math.floor(age / HOUR), 'hour', 'hours')} ago`
  return `${plural(Math.floor(age / DAY), 'day', 'days')} ago`
}

export type RatesLineInput = {
  /** When the loaded rates were fetched; null while only the built-in defaults are in use */
  updatedAt: number | null
  /** The rates come from the offline snapshot and no refresh has succeeded since */
  stale: boolean
  refreshing: boolean
  /** The last "Refresh now" from this dialog fetched nothing */
  failed: boolean
}

const HOURLY = 'Refreshes hourly while you are online.'

/** The line under "Exchange rates": how old the rates are, and what happens next. */
export function ratesLine({ updatedAt, stale, refreshing, failed }: RatesLineInput, now: number): string {
  if (refreshing) return 'Fetching the latest rates…'
  if (updatedAt === null) {
    return failed
      ? "Couldn't reach the rates service. Using built-in rates, which may be out of date."
      : 'Using built-in rates until the latest can be fetched.'
  }
  const ago = formatAgoLong(updatedAt, now)
  if (failed) return `Couldn't reach the rates service. Using rates from ${ago}.`
  if (stale) return `Using rates saved ${ago}. ${HOURLY}`
  return `Updated ${ago}. ${HOURLY}`
}

export type FolderBackupLineInput = {
  status: 'unsupported' | 'off' | 'on' | 'paused' | 'failed'
  folderName: string | null
  lastWrittenAt: number | null
  /** The browser refused the last Allow */
  refused: boolean
  /** The backup file's name */
  fileName: string
}

export type FolderBackupLines = {
  title: string
  /** An outline tag after the title, only in the two states that need the user */
  tag: 'Paused' | 'Failed' | null
  /** What is happening, or what to do */
  note: string
  /** A quieter second line: when the last backup was written, where the note does not say */
  detail: string | null
}

/** The "Back up to a folder" row of Settings > Data, in each of its states. */
export function folderBackupLines(
  { status, folderName, lastWrittenAt, refused, fileName }: FolderBackupLineInput,
  now: number,
): FolderBackupLines {
  const title = `Backing up to “${folderName ?? 'your folder'}”`
  const last = lastWrittenAt === null ? null : `Last backup ${formatAgoLong(lastWrittenAt, now)}.`
  switch (status) {
    case 'unsupported':
      return {
        title: 'Back up to a folder',
        tag: null,
        note: 'Not available in this browser. Chrome and Edge on a computer can do this; Export all… works everywhere.',
        detail: null,
      }
    case 'off':
      return {
        title: 'Back up to a folder',
        tag: null,
        note: 'Pick a folder, such as one MEGA or iCloud Drive syncs, and JotCalc keeps a backup file there as you work.',
        detail: null,
      }
    case 'on':
      return {
        title,
        tag: null,
        note:
          lastWrittenAt === null
            ? 'Writing the first backup…'
            : `Last backup ${formatAgoLong(lastWrittenAt, now)}, in ${fileName}.`,
        detail: null,
      }
    case 'paused':
      return {
        title,
        tag: 'Paused',
        note: refused
          ? "The browser didn't allow it. Choose the folder again to carry on, or turn this off."
          : 'Your browser wants your OK again on this visit. Choose “Allow on every visit” and it stops asking.',
        detail: last,
      }
    case 'failed':
      return {
        title,
        tag: 'Failed',
        note: "Couldn't write to this folder. It may have been moved, renamed or deleted; choose it again.",
        detail: last,
      }
  }
}

/** The notice over the status bar while the folder backup needs the user. */
export function folderBackupNotice(status: 'paused' | 'failed', folderName: string | null): string {
  const folder = `“${folderName ?? 'your folder'}”`
  return status === 'paused' ? `Backup to ${folder} is paused.` : `Couldn't back up to ${folder}.`
}
