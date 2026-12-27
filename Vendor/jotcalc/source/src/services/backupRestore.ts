import type { SheetRecord } from './db'

/** What a backup file's `app` field says: this app's name, or the one it had before the rename. */
const BACKUP_APP_NAMES = ['jotcalc', 'solve']

const CHOOSE_ANOTHER = 'Nothing was imported. Choose a file made by Export all… or Export > JSON.'

/** Why a file was refused (`message`), and what to do about it (`next`). */
export class ImportFileError extends Error {
  readonly next: string

  constructor(message: string, next: string = CHOOSE_ANOTHER) {
    super(message)
    this.next = next
  }
}

function isRecord(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

function sheetFromBackup(value: unknown, index: number): SheetRecord {
  if (!isRecord(value)) throw new ImportFileError(`Sheet ${index + 1} is not a sheet.`)
  const { id, name, content, updatedAt, favorite, folder } = value
  if (typeof id !== 'string' || id === '') throw new ImportFileError(`Sheet ${index + 1} has no id.`)
  if (typeof name !== 'string' || typeof content !== 'string') {
    throw new ImportFileError(`Sheet ${index + 1} has no name or content.`)
  }
  if (typeof updatedAt !== 'number' || !Number.isFinite(updatedAt)) {
    throw new ImportFileError(`Sheet ${index + 1} has no saved time.`)
  }
  // A saved time in the future (a clock that was ahead, or a hand-edited file)
  // counts as now, so a restored sheet can never outrank edits made after it.
  const record: SheetRecord = { id, name, content, updatedAt: Math.min(updatedAt, Date.now()) }
  if (typeof favorite === 'boolean') record.favorite = favorite
  if (typeof folder === 'string') record.folder = folder
  return record
}

/**
 * The sheets of a backup file (written by `buildBackup`, under this app's name
 * or the earlier one), or null when the text is not a backup at all and should
 * be imported as an ordinary file. A file that looks like a backup but is
 * damaged throws ImportFileError: nothing is imported from it.
 */
export function parseBackup(text: string): SheetRecord[] | null {
  let data: unknown
  try {
    data = JSON.parse(text.charCodeAt(0) === 0xfeff ? text.slice(1) : text)
  } catch {
    return null
  }
  if (!isRecord(data)) return null
  const appKnown = typeof data.app === 'string' && BACKUP_APP_NAMES.includes(data.app)
  if (data.kind !== 'backup' && !(appKnown && 'sheets' in data)) return null
  if (!appKnown || data.kind !== 'backup') throw new ImportFileError('This backup is not from JotCalc.')
  if (data.version !== 1) {
    throw new ImportFileError(
      'This backup is from a version JotCalc cannot read.',
      'Nothing was imported. Reload the page to get the latest version, then import it again.',
    )
  }
  if (!Array.isArray(data.sheets)) throw new ImportFileError('This backup has no sheets in it.')
  return data.sheets.map(sheetFromBackup)
}

export type ImportedFile = { kind: 'backup'; sheets: SheetRecord[] } | { kind: 'sheet'; sheet: SheetRecord }

/**
 * What an imported file is. Only the JSON the app itself writes is accepted:
 * a backup from Export all, or one sheet from Export > JSON. Anything else
 * throws ImportFileError and nothing is imported.
 */
export function parseImportFile(text: string): ImportedFile {
  const sheets = parseBackup(text)
  if (sheets) return { kind: 'backup', sheets }
  let data: unknown
  try {
    data = JSON.parse(text.charCodeAt(0) === 0xfeff ? text.slice(1) : text)
  } catch {
    throw new ImportFileError('Only .json files exported from JotCalc can be imported.')
  }
  if (
    isRecord(data) &&
    typeof data.id === 'string' &&
    typeof data.name === 'string' &&
    typeof data.content === 'string' &&
    typeof data.updatedAt === 'number'
  ) {
    return { kind: 'sheet', sheet: sheetFromBackup(data, 0) }
  }
  throw new ImportFileError('This file is not a sheet or backup exported from JotCalc.')
}

export type BackupRestorePlan = {
  /** Sheets to write: new ids, and ids whose backup copy is newer. Stored as exported. */
  toWrite: SheetRecord[]
  added: number
  updated: number
  skipped: number
}

/**
 * Merge a backup into what is stored. A new id is added; an id that exists
 * keeps whichever copy has the later `updatedAt` (a tie keeps the local one),
 * so a backup never overwrites newer edits. If the file repeats an id, only
 * its newest copy counts.
 */
export function planBackupRestore(local: readonly SheetRecord[], incoming: readonly SheetRecord[]): BackupRestorePlan {
  const newest = new Map<string, SheetRecord>()
  for (const sheet of incoming) {
    const seen = newest.get(sheet.id)
    if (!seen || sheet.updatedAt > seen.updatedAt) newest.set(sheet.id, sheet)
  }
  const localById = new Map(local.map((sheet) => [sheet.id, sheet]))
  const plan: BackupRestorePlan = { toWrite: [], added: 0, updated: 0, skipped: 0 }
  for (const sheet of newest.values()) {
    const existing = localById.get(sheet.id)
    if (!existing) {
      plan.toWrite.push(sheet)
      plan.added += 1
    } else if (sheet.updatedAt > existing.updatedAt) {
      plan.toWrite.push(sheet)
      plan.updated += 1
    } else {
      plan.skipped += 1
    }
  }
  return plan
}

const sheets = (n: number) => (n === 1 ? '1 sheet' : `${n} sheets`)

/** The notice after a restore, e.g. "Restored 3 sheets. 1 sheet was already up to date." */
export function restoreSummary(added: number, updated: number, skipped: number): string {
  const parts: string[] = []
  if (added > 0) parts.push(`Restored ${sheets(added)}.`)
  if (updated > 0) parts.push(`Updated ${sheets(updated)} from the backup.`)
  if (skipped > 0) parts.push(`Kept ${sheets(skipped)} as ${skipped === 1 ? 'it is' : 'they are'}: already up to date or edited since.`)
  return parts.length > 0 ? parts.join(' ') : 'The backup had no sheets.'
}
