import { db } from './db'
import type { SheetRecord } from './db'
const uuid = (): string => crypto.randomUUID()

/**
 * Local-first sheet persistence (Dexie only — no auth, no remote, no user id).
 * The one remaining network dependency in the app is the optional rates
 * refresh, which fails silently elsewhere.
 */

const byUpdatedDesc = (a: SheetRecord, b: SheetRecord) => b.updatedAt - a.updatedAt

export async function loadSheets(): Promise<SheetRecord[]> {
  const sheets = await db.sheets.toArray()
  if (sheets.length === 0) {
    // First run (or everything deleted): guarantee one empty sheet so the
    // editor's empty state is reachable and the rail is never empty
    // (decisions log Q3).
    return [await createSheet('Untitled')]
  }
  return sheets.sort(byUpdatedDesc)
}

export async function saveSheet(sheet: SheetRecord): Promise<void> {
  await db.sheets.put({ ...sheet, updatedAt: Date.now() })
}

export async function createSheet(name = 'Untitled'): Promise<SheetRecord> {
  const record: SheetRecord = {
    id: uuid(),
    name,
    content: '',
    updatedAt: Date.now(),
    favorite: false,
    folder: 'Unsorted',
  }
  await db.sheets.put(record)
  return record
}

export async function toggleFavorite(sheetId: string, value: boolean): Promise<void> {
  const sheet = await db.sheets.get(sheetId)
  if (!sheet) return
  // Persisted flag only — deliberately does NOT touch updatedAt, so favoriting
  // never reorders the rail ("most recently modified first, always").
  await db.sheets.put({ ...sheet, favorite: value })
}

export async function deleteSheet(sheetId: string): Promise<void> {
  // Hard delete — the soft-delete layer went with sync.
  await db.sheets.delete(sheetId)
}
