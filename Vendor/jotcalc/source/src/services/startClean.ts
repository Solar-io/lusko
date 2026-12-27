import Dexie from 'dexie'
import { db } from './db'
import { APP_LOG_KEY, logEvent } from './appLog'
import { DB_MIGRATED_KEY, deleteLegacyData, STARTED_CLEAN_KEY } from './legacyMigration'

/**
 * Start clean (Settings > Data): delete every sheet, setting and the remembered
 * backup folder. The app log stays, and so do backup files already written. The
 * caller reloads afterwards.
 *
 * Data under the app's earlier names goes too, unless it was never copied across
 * (legacyMigration.ts). The marker is written first and kept, so nothing from
 * those names is ever brought back.
 */
export async function startClean(): Promise<void> {
  localStorage.setItem(STARTED_CLEAN_KEY, '1')
  await db.delete()
  await deleteLegacyData(localStorage)
  await Dexie.delete('jotcalc-folder-backup')
  // Only this app's keys: another app can share the origin.
  const keep = [APP_LOG_KEY, STARTED_CLEAN_KEY, DB_MIGRATED_KEY]
  for (const key of Object.keys(localStorage)) {
    if (key.startsWith('jotcalc-') && !keep.includes(key)) localStorage.removeItem(key)
  }
  logEvent('info', 'Started clean: sheets and settings deleted')
}
