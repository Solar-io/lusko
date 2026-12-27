import { BOOT_SHEET_ID, useDocumentStore } from './documentStore'
import { useSheetsStore } from './sheetsStore'
import { db } from '../services/db'
import { logEvent } from '../services/appLog'
import type { SheetRecord } from '../services/db'
import { planBackupRestore } from '../services/backupRestore'
import { createSheet, deleteSheet, loadSheets, saveSheet, toggleFavorite } from '../services/sheets'
import {
  exportAllSheets,
  exportSheetToCsv,
  exportSheetToHtml,
  exportSheetToJson,
  parseImportedText,
} from '../services/exporter'
import { deriveSheetTitle, sheetNameFor, UNTITLED } from '../lib/sheetText'
import type { ExportFormat } from '../lib/commands'

/**
 * Sheet session (build plan 1.2): opening, creating, deleting, pinning,
 * importing, exporting and saving sheets, as plain functions over the stores
 * and the services. The sidebar, the header menus, the keyboard layer and
 * (later) the palette and the phone UI all call these, so there is one
 * implementation of each.
 *
 * The one piece of state kept here is what was last written to (or read from)
 * storage for each sheet. The autosave compares the live document with it, so
 * merely OPENING a sheet never rewrites it or bumps its time to "Just now",
 * and an edit that is typed and then undone is still saved.
 */

/** What storage holds for each sheet, as `name + content`, keyed by sheet id. */
const persisted = new Map<string, string>()
/** Sheets deleted this session: a save still in flight must not bring one back. */
const deleted = new Set<string>()
/** Writes still in flight, by sheet id. */
const pending = new Map<string, Promise<void>>()

const snapshot = (name: string, content: string) => `${name}\u0000${content}`

/** The id of the document before the first sheet has loaded. */
const NO_SHEET = BOOT_SHEET_ID

/**
 * Which sheet is open, so a reload reopens it (and not merely the most
 * recently edited one). Per device, like the rest of the UI state.
 */
export const OPEN_SHEET_KEY = 'jotcalc-open-sheet-v1'

function rememberOpenSheet(id: string) {
  try {
    localStorage.setItem(OPEN_SHEET_KEY, id)
  } catch {
    // Unpersisted is fine: the next boot opens the newest sheet.
  }
}

function rememberedOpenSheet(): string | null {
  try {
    return localStorage.getItem(OPEN_SHEET_KEY)
  } catch {
    return null
  }
}

/** Put a stored sheet in the editor and remember it as saved (and as the open one). */
function show(record: SheetRecord) {
  rememberOpenSheet(record.id)
  const name = sheetNameFor(record.content)
  persisted.set(record.id, snapshot(name, record.content))
  useDocumentStore.getState().setSheet(record.id, name, record.content)
  useDocumentStore.getState().setSelection(0)
  useSheetsStore.getState().setActive(record.id)
}

/** True when the open document differs from what storage holds for it. */
export function hasUnsavedChanges(): boolean {
  const { sheetId, sheetName, content } = useDocumentStore.getState()
  if (sheetId === NO_SHEET || deleted.has(sheetId)) return false
  return persisted.get(sheetId) !== snapshot(sheetName || UNTITLED, content)
}

/**
 * Write the open document if it changed since it was loaded or last saved.
 * Reads the document synchronously, so a caller can switch sheets right after
 * calling it and the edit still lands on the sheet it was made on. Keeps
 * every other field of the stored record (the pin, the folder).
 */
export async function saveIfChanged(): Promise<'saved' | 'unchanged'> {
  const { sheetId, sheetName, content } = useDocumentStore.getState()
  if (sheetId === NO_SHEET || deleted.has(sheetId)) return 'unchanged'
  const name = sheetName || UNTITLED
  const key = snapshot(name, content)
  if (persisted.get(sheetId) === key) {
    // Already on its way: a caller about to leave the sheet needs to know if it fails.
    await pending.get(sheetId)
    return 'unchanged'
  }

  const stored = useSheetsStore.getState().sheets.find((sheet) => sheet.id === sheetId)
  const record: SheetRecord = { ...stored, id: sheetId, name, content, updatedAt: Date.now() }
  const previous = persisted.get(sheetId)
  persisted.set(sheetId, key)
  const write = saveSheet(record)
  pending.set(sheetId, write)
  try {
    await write
  } catch (error) {
    logEvent('error', 'Save failed:', error)
    // Let the next attempt retry.
    if (previous === undefined) persisted.delete(sheetId)
    else persisted.set(sheetId, previous)
    throw error
  } finally {
    if (pending.get(sheetId) === write) pending.delete(sheetId)
  }
  if (!deleted.has(sheetId)) useSheetsStore.getState().upsertSheet(record)
  return 'saved'
}

/** True while the open document is not yet safely in storage. */
export function mustSaveFirst(): boolean {
  return pending.has(useDocumentStore.getState().sheetId) || hasUnsavedChanges()
}

/**
 * Before the editor shows something else: wait until the open sheet is stored.
 * Rejects when it can't be, and the caller then stays on the sheet, so the edit
 * is not lost. With nothing to save it does not wait at all.
 */
export async function saveBeforeLeaving(): Promise<void> {
  while (mustSaveFirst()) await saveIfChanged()
}

/**
 * Boot: load every sheet and reopen the one that was open, or, when it no
 * longer exists (or none was recorded), the most recently edited one.
 */
export async function bootSession(): Promise<void> {
  const all = await loadSheets() // creates one empty sheet on first run
  useSheetsStore.getState().setSheets(all)
  const { sheets } = useSheetsStore.getState()
  const remembered = rememberedOpenSheet()
  const open = sheets.find((sheet) => sheet.id === remembered) ?? sheets[0]
  if (open) show(open)
}

/**
 * Open a sheet from the list. Unsaved edits on the current sheet are written
 * first; false (and no change) when they can't be. With nothing to save the
 * sheet is shown before this returns.
 */
export async function openSheet(id: string): Promise<boolean> {
  const find = () => useSheetsStore.getState().sheets.find((sheet) => sheet.id === id)
  if (!find()) return false
  if (useDocumentStore.getState().sheetId === id) return true
  if (mustSaveFirst()) {
    try {
      await saveBeforeLeaving()
    } catch {
      return false
    }
  }
  const next = find()
  if (!next) return false
  show(next)
  return true
}

export async function newSheet(): Promise<SheetRecord> {
  if (mustSaveFirst()) await saveBeforeLeaving()
  const created = await createSheet(UNTITLED)
  useSheetsStore.getState().upsertSheet(created)
  show(created)
  return created
}

/**
 * Delete a sheet. The list is re-read from storage afterwards, which also
 * creates a fresh empty sheet when the last one went, so there is always a
 * sheet open.
 */
export async function removeSheet(id: string): Promise<void> {
  deleted.add(id)
  persisted.delete(id)
  await deleteSheet(id)
  const all = await loadSheets()
  useSheetsStore.getState().setSheets(all)
  const openId = useDocumentStore.getState().sheetId
  if (openId === id || !all.some((sheet) => sheet.id === openId)) {
    const first = useSheetsStore.getState().sheets[0]
    if (first) show(first)
  }
}

/** Pin or unpin. Pinning never changes `updatedAt`, so it never reorders a group. */
export async function togglePin(id: string): Promise<boolean> {
  const sheet = useSheetsStore.getState().sheets.find((candidate) => candidate.id === id)
  if (!sheet) return false
  const value = sheet.favorite !== true
  useSheetsStore.getState().toggleFavoriteLocal(id, value)
  await toggleFavorite(id, value)
  return value
}

/**
 * The content an imported file becomes. A sheet is named by its first `#`
 * line, so a file without one gets its file name as that line; otherwise the
 * name would be lost the moment the sheet is opened or edited.
 */
export function importedContent(text: string, fileName: string): string {
  const parsed = parseImportedText(text, fileName)
  if (deriveSheetTitle(parsed.content) !== null || parsed.name === UNTITLED) return parsed.content
  return parsed.content === '' ? `# ${parsed.name}` : `# ${parsed.name}\n${parsed.content}`
}

/**
 * Import a sheet file (JSON): it fills the open sheet when that sheet is empty,
 * otherwise it becomes a new sheet. Either way it is saved straight away.
 */
export async function importText(text: string, fileName: string): Promise<{ id: string; created: boolean }> {
  const content = importedContent(text, fileName)
  const name = sheetNameFor(content)
  const doc = useDocumentStore.getState()

  if (doc.sheetId !== NO_SHEET && doc.content.trim() === '') {
    doc.setSheet(doc.sheetId, name, content)
    doc.setSelection(0)
    await saveIfChanged()
    return { id: doc.sheetId, created: false }
  }

  await saveBeforeLeaving()
  const created = await createSheet(name)
  const record: SheetRecord = { ...created, name, content, updatedAt: Date.now() }
  await saveSheet(record)
  useSheetsStore.getState().upsertSheet(record)
  show(record)
  return { id: record.id, created: true }
}

/**
 * Restore the sheets of a backup (see `planBackupRestore` for the rules). They
 * are written exactly as exported, with their own `updatedAt`. When anything
 * was written, the newest restored sheet opens, which also keeps the editor
 * from holding a stale copy of a sheet the backup just replaced.
 */
export async function restoreBackup(
  incoming: readonly SheetRecord[],
): Promise<{ added: number; updated: number; skipped: number }> {
  await saveBeforeLeaving()
  const plan = planBackupRestore(liveSheets(), incoming)
  if (plan.toWrite.length > 0) {
    await db.sheets.bulkPut(plan.toWrite)
    for (const sheet of plan.toWrite) {
      deleted.delete(sheet.id)
      useSheetsStore.getState().upsertSheet(sheet)
    }
    show(plan.toWrite.reduce((a, b) => (b.updatedAt > a.updatedAt ? b : a)))
  }
  return { added: plan.added, updated: plan.updated, skipped: plan.skipped }
}

/** The open sheet as it is right now (the stored record lags the editor by the autosave delay). */
export function liveSheet(): SheetRecord {
  const { sheetId, sheetName, content } = useDocumentStore.getState()
  const stored = useSheetsStore.getState().sheets.find((sheet) => sheet.id === sheetId)
  return { ...stored, id: sheetId, name: sheetName || UNTITLED, content, updatedAt: stored?.updatedAt ?? Date.now() }
}

/** Every sheet, with the open one as it is right now. */
export function liveSheets(): SheetRecord[] {
  const live = liveSheet()
  return useSheetsStore.getState().sheets.map((sheet) => (sheet.id === live.id ? live : sheet))
}

export function exportSheet(format: ExportFormat): void {
  const sheet = liveSheet()
  if (format === 'csv') exportSheetToCsv(sheet)
  else if (format === 'html') exportSheetToHtml(sheet)
  else exportSheetToJson(sheet)
}

export function exportAll(): void {
  exportAllSheets(liveSheets())
}

/** Test seam: forget what was loaded and deleted (each test starts a clean session). */
export function resetSessionForTests(): void {
  persisted.clear()
  pending.clear()
  deleted.clear()
}
