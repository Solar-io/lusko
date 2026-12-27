import Dexie from 'dexie'

/**
 * One-time carry-over from the app's earlier storage names. Everything lives
 * under the `jotcalc` name now; people who used the app before the rename have
 * their sheets and settings under the old names. This is the only code that
 * knows those names. Carrying across only ever READS them, so they stay as a
 * fallback. Only Start clean deletes them, and only once the database there was
 * copied: an uncopied one is the only copy of those sheets.
 */

const OLD_PREFIX = 'solve-'
const NEW_PREFIX = 'jotcalc-'
const OLD_DB_NAME = 'solve-db'

/** localStorage keys, without the prefix. The theme keys are handled separately (see below). */
const PLAIN_KEYS = ['editor-prefs', 'ui-v1', 'open-sheet-v1', 'last-seen-version', 'logger-config'] as const

/** Set once the old database has been looked at, so a sheet deleted later never reappears. */
export const DB_MIGRATED_KEY = 'jotcalc-legacy-db-migrated'

/** Set by Start clean (startClean.ts): from then on nothing is carried across from the earlier names. */
export const STARTED_CLEAN_KEY = 'jotcalc-started-clean'

function read(storage: Storage, key: string): string | null {
  try {
    return storage.getItem(key)
  } catch {
    return null
  }
}

function copyIfAbsent(storage: Storage, name: string): void {
  try {
    if (storage.getItem(NEW_PREFIX + name) !== null) return
    const old = storage.getItem(OLD_PREFIX + name)
    if (old !== null) storage.setItem(NEW_PREFIX + name, old)
  } catch {
    // Storage unavailable or full: the app starts with defaults, as before.
  }
}

/**
 * Copy each old localStorage key to its new name when the new one is absent.
 * Synchronous and idempotent; must run before any store reads its key.
 *
 * The old theme keys v3 / v2 are inputs to the theme store's own migration, which
 * only runs when there is no v4 value; copying them once a v4 value exists
 * (whatever its origin) would only leave dead keys behind, so they are skipped.
 */
export function migrateLegacyLocalStorage(storage: Storage): void {
  if (read(storage, STARTED_CLEAN_KEY) !== null) return
  for (const name of PLAIN_KEYS) copyIfAbsent(storage, name)
  copyIfAbsent(storage, 'theme-v4')
  if (read(storage, NEW_PREFIX + 'theme-v4') !== null) return
  copyIfAbsent(storage, 'theme-v3')
  copyIfAbsent(storage, 'theme-v2')
}

/** Sync-era fields the old database could still carry on a never-upgraded install. */
const LEGACY_SYNC_FIELDS = ['syncedAt', 'userId', 'version', 'deleted', 'pendingSync'] as const

function cleanRow(table: string, row: unknown): unknown {
  if (table !== 'sheets' || typeof row !== 'object' || row === null) return row
  const record = { ...(row as Record<string, unknown>) }
  if (record.deleted === true) return null
  for (const field of LEGACY_SYNC_FIELDS) delete record[field]
  return record
}

/** bulkAdd rejects when some keys already exist; the rest are still added, and existing rows stay. */
function ignoreExisting(error: unknown): void {
  if (error instanceof Dexie.BulkError) return
  throw error
}

/**
 * Copy every table of the old database into `target` when `target` has no
 * sheets and this has not been done before. Rows already in `target` win:
 * nothing is overwritten. Only reads happen on the old database.
 */
export async function migrateLegacyDatabase(target: Dexie, storage: Storage): Promise<void> {
  if (read(storage, DB_MIGRATED_KEY) !== null || read(storage, STARTED_CLEAN_KEY) !== null) return
  if ((await target.table('sheets').count()) > 0) return
  if (!(await Dexie.exists(OLD_DB_NAME))) return

  const legacy = new Dexie(OLD_DB_NAME)
  try {
    await legacy.open()
    const copied: Array<[string, unknown[]]> = []
    for (const table of legacy.tables) {
      if (!target.tables.some((t) => t.name === table.name)) continue
      const rows = (await table.toArray()).map((row) => cleanRow(table.name, row)).filter((row) => row !== null)
      copied.push([table.name, rows])
    }
    await target.transaction('rw', target.tables, async () => {
      for (const [name, rows] of copied) await target.table(name).bulkAdd(rows).catch(ignoreExisting)
    })
    try {
      storage.setItem(DB_MIGRATED_KEY, '1')
    } catch {
      // Without the flag the copy is retried only while the new database has no sheets.
    }
  } finally {
    legacy.close()
  }
}

/** True when the earlier database exists and was never copied across. */
export async function hasUncopiedLegacyData(storage: Storage): Promise<boolean> {
  return read(storage, DB_MIGRATED_KEY) === null && (await Dexie.exists(OLD_DB_NAME))
}

/** Delete the earlier database and keys, unless the database was never copied across. */
export async function deleteLegacyData(storage: Storage): Promise<void> {
  if (await hasUncopiedLegacyData(storage)) return
  await Dexie.delete(OLD_DB_NAME)
  for (const name of [...PLAIN_KEYS, 'theme-v4', 'theme-v3', 'theme-v2']) storage.removeItem(OLD_PREFIX + name)
}
