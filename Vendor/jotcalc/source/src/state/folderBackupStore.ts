import { create } from 'zustand'
import { backupText, browserPlatform, sheetsFingerprint } from '../services/folderBackup'
import type { FolderBackupPlatform, FolderBackupRecord } from '../services/folderBackup'
import { useSheetsStore } from './sheetsStore'

/**
 * Folder backup (Settings > Data): once a folder is chosen, every change to
 * the stored sheets is written to a backup file in it, a moment after the
 * last change. The folder is remembered between visits; on a later visit the
 * browser may want the user's OK again before JotCalc can write there, which
 * is the `paused` state, and Allow (a click, so the browser can ask) resumes.
 *
 * - `unsupported`: the browser has no folder picker. The row is shown, off.
 * - `off`: no folder chosen.
 * - `on`: writing to the folder.
 * - `paused`: a folder is chosen but the browser has not allowed writing this
 *   visit. Nothing is written until Allow.
 * - `failed`: the last write failed (the folder was moved or deleted). Each
 *   later change tries again.
 */

export type FolderBackupStatus = 'unsupported' | 'off' | 'on' | 'paused' | 'failed'

export type FolderBackupState = {
  status: FolderBackupStatus
  /** The chosen folder's own name (the browser does not give its path) */
  folderName: string | null
  lastWrittenAt: number | null
  /** The browser refused the last Allow */
  refused: boolean
  /** The notice (paused or failed) was put away for this visit */
  noticeDismissed: boolean
  dismissNotice: () => void
}

/** Quiet time after the last change before the file is written. */
export const FOLDER_BACKUP_DELAY_MS = 1500

let platform: FolderBackupPlatform = browserPlatform

const initialStatus = (): FolderBackupStatus => (platform.supported() ? 'off' : 'unsupported')

export const useFolderBackupStore = create<FolderBackupState>((set) => ({
  status: initialStatus(),
  folderName: null,
  lastWrittenAt: null,
  refused: false,
  noticeDismissed: false,
  dismissNotice: () => set({ noticeDismissed: true }),
}))

const setState = useFolderBackupStore.setState
const status = () => useFolderBackupStore.getState().status

/** The remembered folder, as stored. */
let record: FolderBackupRecord | null = null
let timer: ReturnType<typeof setTimeout> | undefined
let writing: Promise<void> | null = null
let writeAgain = false

const errorName = (error: unknown) =>
  typeof error === 'object' && error !== null && 'name' in error ? String((error as { name: unknown }).name) : ''

/** The browser took back (or never gave) permission to write there. */
const isPermissionError = (error: unknown) => ['NotAllowedError', 'SecurityError'].includes(errorName(error))

async function remember(next: FolderBackupRecord) {
  record = next
  try {
    await platform.save(next)
  } catch (error) {
    // The backup itself still works for this visit; only the next one forgets the folder.
    console.warn('Could not remember the backup folder', error)
  }
}

/** Write the file once, if the sheets changed since the last write (or the last write failed). */
async function writeOnce(): Promise<void> {
  const current = record
  const now = status()
  if (!current || (now !== 'on' && now !== 'failed')) return
  const { sheets } = useSheetsStore.getState()
  // Before the first load there is nothing to back up, and an empty file
  // must never replace a real one.
  if (sheets.length === 0) return
  const fingerprint = sheetsFingerprint(sheets)
  if (now === 'on' && fingerprint === current.fingerprint) return
  const writtenAt = Date.now()
  try {
    await platform.writeFile(current.handle, backupText(sheets, writtenAt))
  } catch (error) {
    if (record !== current) return
    console.warn('Folder backup failed', error)
    // A backup that was working and has just stopped brings the notice back.
    setState({ status: isPermissionError(error) ? 'paused' : 'failed', ...(now === 'on' && { noticeDismissed: false }) })
    return
  }
  // Turned off, or another folder chosen, while this was writing.
  if (record !== current) return
  setState({ status: 'on', lastWrittenAt: writtenAt })
  await remember({ ...current, lastWrittenAt: writtenAt, fingerprint })
}

/** Write now. Writes never overlap: a call during a write runs once more after it. */
export function backupNow(): Promise<void> {
  if (timer !== undefined) {
    clearTimeout(timer)
    timer = undefined
  }
  if (writing) {
    writeAgain = true
    return writing
  }
  writing = (async () => {
    try {
      do {
        writeAgain = false
        await writeOnce()
      } while (writeAgain)
    } finally {
      writing = null
    }
  })()
  return writing
}

/** A change was saved: write it a moment after the last one. */
export function scheduleFolderBackup(): void {
  const now = status()
  if (now !== 'on' && now !== 'failed') return
  if (timer !== undefined) clearTimeout(timer)
  timer = setTimeout(() => {
    timer = undefined
    void backupNow()
  }, FOLDER_BACKUP_DELAY_MS)
}

/** Write a pending change straight away (the page is being hidden). */
export function flushFolderBackup(): Promise<void> {
  if (timer === undefined) return writing ?? Promise.resolve()
  return backupNow()
}

/**
 * Start of a visit: pick up the remembered folder. Writing resumes only if the
 * browser still allows it ("Allow on every visit"); otherwise it waits for
 * Allow.
 */
export async function initFolderBackup(): Promise<void> {
  if (!platform.supported()) {
    setState({ status: 'unsupported' })
    return
  }
  let stored: FolderBackupRecord | null = null
  try {
    stored = await platform.load()
  } catch (error) {
    console.warn('Could not read the backup folder', error)
  }
  if (!stored) return
  // Chosen, or turned off, while this was loading: that choice stands.
  if (record !== null || status() !== 'off') return
  record = stored
  let permission: PermissionState
  try {
    permission = await stored.handle.queryPermission({ mode: 'readwrite' })
  } catch (error) {
    console.warn('Could not check the backup folder', error)
    setState({ status: 'failed', folderName: stored.handle.name, lastWrittenAt: stored.lastWrittenAt })
    return
  }
  if (record !== stored) return
  setState({
    status: permission === 'granted' ? 'on' : 'paused',
    folderName: stored.handle.name,
    lastWrittenAt: stored.lastWrittenAt,
    refused: false,
  })
  if (permission === 'granted') await backupNow()
}

/**
 * Choose a folder (the browser's picker; call it straight from the click) and
 * write the first backup into it. Cancelling the picker changes nothing.
 */
export async function chooseBackupFolder(): Promise<void> {
  let handle: FolderBackupRecord['handle']
  try {
    handle = await platform.pickFolder()
  } catch (error) {
    if (errorName(error) !== 'AbortError') console.warn('Could not open the folder picker', error)
    return
  }
  if (timer !== undefined) clearTimeout(timer)
  timer = undefined
  setState({ status: 'on', folderName: handle.name, lastWrittenAt: null, refused: false, noticeDismissed: false })
  await remember({ handle, lastWrittenAt: null, fingerprint: null })
  await backupNow()
}

/** Paused: ask the browser to allow writing again (call it straight from the click). */
export async function allowBackupFolder(): Promise<void> {
  const current = record
  if (!current) return
  let permission: PermissionState
  try {
    permission = await current.handle.requestPermission({ mode: 'readwrite' })
  } catch (error) {
    console.warn('Could not ask for the backup folder', error)
    permission = 'denied'
  }
  if (record !== current) return
  if (permission !== 'granted') {
    // The notice has had its answer; Settings keeps the way back.
    setState({ status: 'paused', refused: true, noticeDismissed: true })
    return
  }
  setState({ status: 'on', refused: false })
  await backupNow()
}

/** Stop backing up and forget the folder. The last backup file stays where it is. */
export async function turnOffFolderBackup(): Promise<void> {
  if (timer !== undefined) clearTimeout(timer)
  timer = undefined
  record = null
  setState({ status: 'off', folderName: null, lastWrittenAt: null, refused: false })
  try {
    await platform.clear()
  } catch (error) {
    console.warn('Could not forget the backup folder', error)
  }
}

/** Test seam: a fake browser, and a clean slate. */
export function resetFolderBackupForTests(next: FolderBackupPlatform = browserPlatform): void {
  if (timer !== undefined) clearTimeout(timer)
  timer = undefined
  writing = null
  writeAgain = false
  record = null
  platform = next
  setState({ status: initialStatus(), folderName: null, lastWrittenAt: null, refused: false, noticeDismissed: false })
}
