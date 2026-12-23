import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import Dexie from 'dexie'
import { db } from '../../src/services/db'
import {
  DB_MIGRATED_KEY,
  migrateLegacyDatabase,
  migrateLegacyLocalStorage,
} from '../../src/services/legacyMigration'
import { buildBackup } from '../../src/services/exporter'

/**
 * The one-time carry-over from the earlier storage names: localStorage keys
 * and the IndexedDB database. The old data is read, never changed.
 */

const OLD_DB = 'solve-db'

const OLD_SHEETS = [
  { id: 'a', name: 'Rent', content: '1200 + 300', updatedAt: 1000 },
  { id: 'b', name: 'Trip', content: '# Trip\n50 * 3', updatedAt: 2000, favorite: true, folder: 'Travel' },
]

async function seedOldDb(rows: unknown[] = OLD_SHEETS) {
  const old = new Dexie(OLD_DB)
  old.version(5).stores({ sheets: 'id, updatedAt, name, favorite, folder', rates: 'key, updatedAt' })
  await old.open()
  await old.table('sheets').bulkPut(rows)
  await old.table('rates').put({ key: 'usd', payload: { EUR: 0.9 }, updatedAt: 5 })
  old.close()
}

async function oldDbSheets() {
  const old = new Dexie(OLD_DB)
  await old.open()
  const rows = await old.table('sheets').toArray()
  old.close()
  return rows
}

async function freshNewDb() {
  db.close()
  await Dexie.delete('jotcalc-db')
  await db.open()
}

beforeEach(async () => {
  localStorage.clear()
  await Dexie.delete(OLD_DB)
  await freshNewDb()
})

afterEach(async () => {
  await Dexie.delete(OLD_DB)
})

describe('migrateLegacyLocalStorage', () => {
  it('copies each earlier key to its new name and leaves the earlier key as it was', () => {
    localStorage.setItem('solve-editor-prefs', '{"state":{"font":"mono","size":15},"version":0}')
    localStorage.setItem('solve-ui-v1', '{"state":{"sidebarHidden":true},"version":0}')
    localStorage.setItem('solve-open-sheet-v1', 'b')
    localStorage.setItem('solve-last-seen-version', '1.2.0')
    localStorage.setItem('solve-logger-config', '{"level":"debug"}')
    localStorage.setItem('solve-theme-v4', '{"state":{"mode":"dark"},"version":0}')

    migrateLegacyLocalStorage(localStorage)

    expect(localStorage.getItem('jotcalc-editor-prefs')).toBe('{"state":{"font":"mono","size":15},"version":0}')
    expect(localStorage.getItem('jotcalc-ui-v1')).toBe('{"state":{"sidebarHidden":true},"version":0}')
    expect(localStorage.getItem('jotcalc-open-sheet-v1')).toBe('b')
    expect(localStorage.getItem('jotcalc-last-seen-version')).toBe('1.2.0')
    expect(localStorage.getItem('jotcalc-logger-config')).toBe('{"level":"debug"}')
    expect(localStorage.getItem('jotcalc-theme-v4')).toBe('{"state":{"mode":"dark"},"version":0}')
    expect(localStorage.getItem('solve-open-sheet-v1')).toBe('b')
    expect(localStorage.getItem('solve-theme-v4')).toBe('{"state":{"mode":"dark"},"version":0}')
  })

  it('never overwrites a value already under the new name', () => {
    localStorage.setItem('solve-ui-v1', 'old')
    localStorage.setItem('jotcalc-ui-v1', 'new')
    migrateLegacyLocalStorage(localStorage)
    migrateLegacyLocalStorage(localStorage)
    expect(localStorage.getItem('jotcalc-ui-v1')).toBe('new')
  })

  it('carries the v3 and v2 theme keys over while there is no v4 value', () => {
    localStorage.setItem('solve-theme-v3', '{"state":{"mode":"mocha"},"version":0}')
    localStorage.setItem('solve-theme-v2', '{"state":{"mode":"light"},"version":0}')
    migrateLegacyLocalStorage(localStorage)
    expect(localStorage.getItem('jotcalc-theme-v3')).toBe('{"state":{"mode":"mocha"},"version":0}')
    expect(localStorage.getItem('jotcalc-theme-v2')).toBe('{"state":{"mode":"light"},"version":0}')
    expect(localStorage.getItem('jotcalc-theme-v4')).toBeNull()
  })

  it('does not bring the v3 key back once a v4 value exists', () => {
    localStorage.setItem('solve-theme-v3', '{"state":{"mode":"mocha"},"version":0}')
    localStorage.setItem('jotcalc-theme-v4', '{"state":{"mode":"light"},"version":0}')
    migrateLegacyLocalStorage(localStorage)
    expect(localStorage.getItem('jotcalc-theme-v3')).toBeNull()
  })

  it('does nothing on a fresh install', () => {
    migrateLegacyLocalStorage(localStorage)
    expect(localStorage.length).toBe(0)
  })
})

describe('migrateLegacyDatabase', () => {
  it('copies every sheet and rate across and leaves the earlier database untouched', async () => {
    await seedOldDb()
    await migrateLegacyDatabase(db, localStorage)

    expect((await db.sheets.orderBy('updatedAt').toArray())).toEqual(OLD_SHEETS)
    expect(await db.rates.toArray()).toEqual([{ key: 'usd', payload: { EUR: 0.9 }, updatedAt: 5 }])
    expect(await oldDbSheets()).toEqual(OLD_SHEETS)
    expect(localStorage.getItem(DB_MIGRATED_KEY)).toBe('1')
  })

  it('runs through the database ready hook: sheets are there when the app opens', async () => {
    await seedOldDb()
    db.close()
    await Dexie.delete('jotcalc-db')
    await db.open()
    expect(await db.sheets.count()).toBe(2)
  })

  it('a second launch adds nothing and a sheet deleted since does not come back', async () => {
    await seedOldDb()
    await migrateLegacyDatabase(db, localStorage)
    await migrateLegacyDatabase(db, localStorage)
    expect(await db.sheets.count()).toBe(2)

    await db.sheets.clear()
    await migrateLegacyDatabase(db, localStorage)
    expect(await db.sheets.count()).toBe(0)
  })

  it('does nothing when the new database already has sheets', async () => {
    await seedOldDb()
    const mine = { id: 'z', name: 'Mine', content: '1+1', updatedAt: 9 }
    await db.sheets.add(mine)
    await migrateLegacyDatabase(db, localStorage)
    expect(await db.sheets.toArray()).toEqual([mine])
  })

  it('does nothing when there is no earlier database, and does not create one', async () => {
    await migrateLegacyDatabase(db, localStorage)
    expect(await db.sheets.count()).toBe(0)
    expect(await Dexie.exists(OLD_DB)).toBe(false)
  })

  it('drops soft-deleted rows and sync fields from a database that was never upgraded', async () => {
    const old = new Dexie(OLD_DB)
    old.version(4).stores({
      sheets: 'id, updatedAt, name, favorite, folder, userId, pendingSync, deleted',
      rates: 'key, updatedAt',
    })
    await old.open()
    await old.table('sheets').bulkPut([
      { id: 'k', name: 'Keep', content: '2+2', updatedAt: 1, userId: 'u', version: 3, syncedAt: 4 },
      { id: 'd', name: 'Gone', content: '9', updatedAt: 2, deleted: true },
    ])
    old.close()

    await migrateLegacyDatabase(db, localStorage)

    expect(await db.sheets.toArray()).toEqual([{ id: 'k', name: 'Keep', content: '2+2', updatedAt: 1 }])
  })
})

describe('backups', () => {
  it('new backups carry the new app name', () => {
    expect(buildBackup([], 0).app).toBe('jotcalc')
  })
})
