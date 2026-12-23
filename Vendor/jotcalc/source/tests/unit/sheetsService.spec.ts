import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest'
import Dexie from 'dexie'
import { db } from '../../src/services/db'
import { createSheet, deleteSheet, loadSheets, saveSheet, toggleFavorite } from '../../src/services/sheets'

/**
 * fake-indexeddb integration tests for the local-first persistence trim:
 * Dexie v5 upgrade (purge of soft-deleted rows + sync-field strip), hard
 * delete, and the zero-sheets auto-create.
 *
 * The app's `db` singleton registers versions 1..5 at import; each test closes
 * it, deletes the database, and (where an upgrade is under test) re-seeds it
 * through a legacy v4 schema before letting the app db open and upgrade.
 */

const LEGACY_V4_SCHEMA = {
  sheets: 'id, updatedAt, name, favorite, folder, userId, pendingSync, deleted',
  rates: 'key, updatedAt',
}

type LegacySheet = Record<string, unknown>

async function seedLegacyV4(rows: LegacySheet[]) {
  const legacy = new Dexie('jotcalc-db')
  legacy.version(4).stores(LEGACY_V4_SCHEMA)
  await legacy.open()
  await legacy.table('sheets').bulkPut(rows)
  legacy.close()
}

async function resetDatabase() {
  db.close()
  await Dexie.delete('jotcalc-db')
}

beforeEach(async () => {
  await resetDatabase()
})

afterEach(() => {
  // The sort spec freezes the clock; restore it no matter how a test ends.
  vi.useRealTimers()
})

describe('Dexie v5 upgrade (local-first trim)', () => {
  it('purges soft-deleted rows and strips sync fields on upgrade to v5', async () => {
    await seedLegacyV4([
      {
        id: 'keeper',
        name: 'Keeper',
        content: 'a = 1',
        updatedAt: 1_000,
        syncedAt: 1_500,
        userId: 'user-1',
        version: 2,
        pendingSync: true,
      },
      {
        id: 'soft-deleted',
        name: 'Deleted',
        content: 'b = 2',
        updatedAt: 2_000,
        deleted: true,
        pendingSync: true,
      },
    ])

    // Opening the app db runs the v4 -> v5 upgrade (purge + strip).
    await db.open()

    const gone = await db.sheets.get('soft-deleted')
    expect(gone).toBeUndefined()

    const keeper = await db.sheets.get('keeper')
    expect(keeper).toBeDefined()
    expect(keeper?.name).toBe('Keeper')
    // No user id — or any sync-era field — survives anywhere in the record.
    expect(JSON.stringify(keeper)).not.toContain('userId')
    expect(JSON.stringify(keeper)).not.toContain('pendingSync')
    expect(JSON.stringify(keeper)).not.toContain('syncedAt')
    expect(JSON.stringify(keeper)).not.toContain('deleted')
  })

  it('leaves clean v4 rows untouched apart from the field strip', async () => {
    await seedLegacyV4([
      { id: 'plain', name: 'Plain', content: 'x = 9', updatedAt: 5_000, favorite: true },
    ])
    await db.open()

    const plain = await db.sheets.get('plain')
    expect(plain).toEqual({ id: 'plain', name: 'Plain', content: 'x = 9', updatedAt: 5_000, favorite: true })
  })
})

describe('sheets service (hard delete, no user id)', () => {
  beforeEach(async () => {
    // Reopen the (deleted) singleton at v5 for these tests.
    await db.open()
  })

  it('deleteSheet is a HARD delete — the row is gone from IndexedDB', async () => {
    const created = await createSheet('Doomed')
    expect(await db.sheets.get(created.id)).toBeDefined()

    await deleteSheet(created.id)

    expect(await db.sheets.get(created.id)).toBeUndefined()
  })

  it('toggleFavorite persists the flag without bumping updatedAt', async () => {
    const created = await createSheet('Fav')
    const before = (await db.sheets.get(created.id))?.updatedAt

    await toggleFavorite(created.id, true)

    const after = await db.sheets.get(created.id)
    expect(after?.favorite).toBe(true)
    expect(after?.updatedAt).toBe(before)
  })

  it('loadSheets sorts by updatedAt desc', async () => {
    // saveSheet stamps updatedAt itself (Date.now()) — the caller's literal
    // is discarded — so the old literals 100/200 left the outcome hostage to
    // same-millisecond tie order, which falls back to uuid order (the QA-1
    // 27.5% flake). Freeze the clock and STEP it between writes: only Date
    // is faked (fake-indexeddb keeps its real scheduling) and the stamped
    // timestamps are literal by construction.
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(1_000))
    const first = await createSheet('First')
    await saveSheet({ ...first, content: 'a' })
    vi.setSystemTime(new Date(2_000))
    const second = await createSheet('Second')
    await saveSheet({ ...second, content: 'b' })

    const sheets = await loadSheets()
    expect(sheets.map((s) => s.name)).toEqual(['Second', 'First'])
    // Hardcoded stamps: if Date faking ever silently stops working, the
    // real clock (~1.77e12) fails here instead of reintroducing the flake.
    expect(sheets.map((s) => s.updatedAt)).toEqual([2_000, 1_000])
  })

  it('loadSheets auto-creates one empty sheet when the store is empty (Q3)', async () => {
    const sheets = await loadSheets()
    expect(sheets).toHaveLength(1)
    expect(sheets[0].name).toBe('Untitled')
    expect(sheets[0].content).toBe('')
    // Persisted, not just returned
    expect(await db.sheets.get(sheets[0].id)).toBeDefined()
  })
})
