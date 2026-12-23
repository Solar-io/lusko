import Dexie from 'dexie'
import type { Table } from 'dexie'
import type { SheetRecord } from './db'
import { buildBackup } from './exporter'

/**
 * Folder backup, the platform side: the File System Access calls and where
 * the chosen folder is remembered. state/folderBackupStore.ts decides when to
 * write; this file only knows how.
 *
 * The file is the same JotCalc backup that Export all… downloads
 * (`buildBackup`), so Settings > Import… restores it. It has one fixed name and
 * is replaced on every write; `createWritable` writes to a temporary file and
 * swaps it in on `close()`, so a write that fails part-way leaves the previous
 * backup whole.
 */

export const BACKUP_FILE_NAME = 'jotcalc-backup.json'

type ReadWrite = { mode: 'readwrite' }

/** The permission calls Chrome and Edge add to a handle (not in TypeScript's DOM lib). */
export type BackupFolderHandle = FileSystemDirectoryHandle & {
  queryPermission(descriptor: ReadWrite): Promise<PermissionState>
  requestPermission(descriptor: ReadWrite): Promise<PermissionState>
}

type DirectoryPicker = (options: { id: string; mode: 'readwrite'; startIn: 'documents' }) => Promise<BackupFolderHandle>

/** What is remembered between visits. */
export type FolderBackupRecord = {
  handle: BackupFolderHandle
  /** When the backup file was last written; null until the first write */
  lastWrittenAt: number | null
  /** `sheetsFingerprint` of what that write held, so an unchanged set is not written again */
  fingerprint: string | null
}

/**
 * Whether this browser can write to a folder the user picks. A feature check,
 * never a browser name: Chrome and Edge on a computer have the picker; Safari,
 * Firefox, phones, and Brave (unless its flag is on) do not.
 */
export function folderBackupSupported(scope: object = globalThis): boolean {
  return typeof (scope as { showDirectoryPicker?: unknown }).showDirectoryPicker === 'function'
}

/** The backup file's text: the Export all… format, indented the same way. */
export function backupText(sheets: readonly SheetRecord[], now: number): string {
  return JSON.stringify(buildBackup(sheets, now), null, 2)
}

/**
 * A short fingerprint of the sheets (cyrb53 over their JSON). Equal sheets
 * give an equal fingerprint, so a reload, or a change that nets out, does not
 * rewrite the file.
 */
export function sheetsFingerprint(sheets: readonly SheetRecord[]): string {
  const text = JSON.stringify(sheets)
  let h1 = 0xdeadbeef
  let h2 = 0x41c6ce57
  for (let i = 0; i < text.length; i += 1) {
    const code = text.charCodeAt(i)
    h1 = Math.imul(h1 ^ code, 2654435761)
    h2 = Math.imul(h2 ^ code, 1597334677)
  }
  h1 = Math.imul(h1 ^ (h1 >>> 16), 2246822507) ^ Math.imul(h2 ^ (h2 >>> 13), 3266489909)
  h2 = Math.imul(h2 ^ (h2 >>> 16), 2246822507) ^ Math.imul(h1 ^ (h1 >>> 13), 3266489909)
  return `${text.length}:${(4294967296 * (2097151 & h2) + (h1 >>> 0)).toString(36)}`
}

/**
 * Everything the store needs from the browser, as one object so tests can
 * hand in a fake folder.
 */
export type FolderBackupPlatform = {
  supported: () => boolean
  /** The browser's folder picker. Rejects with an AbortError when the user cancels. */
  pickFolder: () => Promise<BackupFolderHandle>
  writeFile: (folder: BackupFolderHandle, text: string) => Promise<void>
  load: () => Promise<FolderBackupRecord | null>
  save: (record: FolderBackupRecord) => Promise<void>
  clear: () => Promise<void>
}

class FolderBackupDB extends Dexie {
  folder!: Table<FolderBackupRecord, string>

  constructor() {
    // Its own small database, so the sheets database's schema stays as it is.
    super('jotcalc-folder-backup')
    this.version(1).stores({ folder: '' })
  }
}

let database: FolderBackupDB | null = null
const store = () => (database ??= new FolderBackupDB()).folder
const KEY = 'folder'

export const browserPlatform: FolderBackupPlatform = {
  supported: () => folderBackupSupported(),
  pickFolder: () => {
    const picker = (globalThis as unknown as { showDirectoryPicker: DirectoryPicker }).showDirectoryPicker
    // `id` makes the picker open where it was last left.
    return picker({ id: 'jotcalc-backup', mode: 'readwrite', startIn: 'documents' })
  },
  writeFile: async (folder, text) => {
    const file = await folder.getFileHandle(BACKUP_FILE_NAME, { create: true })
    const writable = await file.createWritable()
    try {
      await writable.write(text)
      await writable.close()
    } catch (error) {
      await writable.abort().catch(() => {})
      throw error
    }
  },
  load: async () => (await store().get(KEY)) ?? null,
  save: async (record) => {
    await store().put(record, KEY)
  },
  clear: async () => {
    await store().delete(KEY)
  },
}
