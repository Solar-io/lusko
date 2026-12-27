import Dexie from 'dexie'
import type { Table } from 'dexie'
import { migrateLegacyDatabase } from './legacyMigration'
import { IDBKeyRange, indexedDB as fakeIndexedDB } from 'fake-indexeddb'

export type SheetRecord = {
  id: string
  name: string
  content: string
  updatedAt: number
  favorite?: boolean
  folder?: string
}

export type RateCacheRecord = {
  key: string
  payload: unknown
  updatedAt: number
}

/** Sync-era fields dropped in the v5 schema (stripped from rows on upgrade). */
const LEGACY_SYNC_FIELDS = ['syncedAt', 'userId', 'version', 'deleted', 'pendingSync'] as const

class JotCalcDB extends Dexie {
  sheets!: Table<SheetRecord, string>
  rates!: Table<RateCacheRecord, string>

  constructor() {
    super('jotcalc-db')
    this.version(1).stores({ sheets: 'id, updatedAt' })
    this.version(2).stores({ sheets: 'id, updatedAt', rates: 'key, updatedAt' })
    this.version(3).stores({ sheets: 'id, updatedAt, name, favorite, folder', rates: 'key, updatedAt' })
    this.version(4).stores({
      sheets: 'id, updatedAt, name, favorite, folder, userId, pendingSync, deleted',
      rates: 'key, updatedAt'
    })
    // Local-first redesign: auth/sync removed. Drop the sync indexes, purge
    // soft-deleted rows (invisible in the old UI's sheet list already), and
    // strip sync fields from what remains. Deletion is hard from here on.
    this.version(5)
      .stores({
        sheets: 'id, updatedAt, name, favorite, folder',
        rates: 'key, updatedAt',
      })
      .upgrade(async (tx) => {
        const sheets = tx.table('sheets')
        await sheets
          .filter((row) => (row as Record<string, unknown>).deleted === true)
          .delete()
        await sheets.toCollection().modify((row) => {
          const record = row as Record<string, unknown>
          for (const field of LEGACY_SYNC_FIELDS) delete record[field]
        })
      })
  }
}

if (typeof globalThis.indexedDB === 'undefined') {
  Dexie.dependencies.indexedDB = fakeIndexedDB as unknown as IDBFactory
  Dexie.dependencies.IDBKeyRange = IDBKeyRange as unknown as typeof globalThis.IDBKeyRange
}

// Storage names changed once; the earlier database is copied across in a
// `ready` handler, which Dexie finishes before it answers any query. (The
// localStorage keys are copied by legacyStorageBoot, imported first by main.tsx.)
export const db = new JotCalcDB()

// Start clean in another tab is deleting the database: close and reload, so
// this tab does not write its open sheet back.
db.on('versionchange', (event) => {
  if (event.newVersion !== null) return
  db.close()
  window.location.reload()
  return false
})

db.on('ready', async () => {
  try {
    await migrateLegacyDatabase(db, localStorage)
  } catch (error) {
    // Never block the app on the carry-over; the old database is untouched and is retried next launch.
    console.warn('Could not carry earlier sheets across', error)
  }
}, true)
