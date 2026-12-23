import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { parseBackup, parseImportFile } from '../../src/services/backupRestore'
import type { SheetRecord } from '../../src/services/db'
import {
  BACKUP_FILE_NAME,
  backupText,
  folderBackupSupported,
  sheetsFingerprint,
} from '../../src/services/folderBackup'
import type { BackupFolderHandle, FolderBackupPlatform, FolderBackupRecord } from '../../src/services/folderBackup'
import {
  allowBackupFolder,
  chooseBackupFolder,
  FOLDER_BACKUP_DELAY_MS,
  flushFolderBackup,
  initFolderBackup,
  resetFolderBackupForTests,
  scheduleFolderBackup,
  turnOffFolderBackup,
  useFolderBackupStore,
} from '../../src/state/folderBackupStore'
import { useSheetsStore } from '../../src/state/sheetsStore'

/**
 * Folder backup: the store's decisions (when to write, what each answer from
 * the browser leads to) against a fake folder. The real File System Access
 * calls are exercised in Chromium by tests/e2e/folder-backup.spec.ts.
 */

const T0 = new Date('2026-11-15T10:00:00Z').getTime()

const KITCHEN: SheetRecord = {
  id: 'kitchen',
  name: 'Kitchen remodel',
  content: '# Kitchen remodel\ncabinets = $8,400\ncounters = $3,150',
  updatedAt: T0 - 60_000,
  favorite: false,
  folder: 'Unsorted',
}
const LISBON: SheetRecord = {
  id: 'lisbon',
  name: 'Lisbon trip',
  content: '# Lisbon trip\nnights = 6\nhotel = €138 × nights',
  updatedAt: T0 - 120_000,
  favorite: true,
  folder: 'Unsorted',
}

type FakeFolder = BackupFolderHandle & {
  files: Map<string, string>
  permission: PermissionState
  /** What requestPermission answers */
  answer: PermissionState
  /** The folder was moved or deleted */
  gone: boolean
}

function fakeFolder(name: string, permission: PermissionState = 'granted'): FakeFolder {
  const folder = {
    name,
    kind: 'directory',
    files: new Map<string, string>(),
    permission,
    answer: 'granted' as PermissionState,
    gone: false,
    queryPermission: vi.fn(async () => folder.permission),
    requestPermission: vi.fn(async () => {
      folder.permission = folder.answer
      return folder.answer
    }),
  }
  return folder as unknown as FakeFolder
}

type FakePlatform = FolderBackupPlatform & {
  stored: FolderBackupRecord | null
  writes: number
  picks: FakeFolder[]
}

function fakePlatform(supported = true): FakePlatform {
  const platform: FakePlatform = {
    stored: null,
    writes: 0,
    picks: [],
    supported: () => supported,
    pickFolder: async () => {
      const next = platform.picks.shift()
      if (!next) throw new DOMException('The user aborted a request.', 'AbortError')
      return next
    },
    writeFile: async (folder, text) => {
      const fake = folder as FakeFolder
      if (fake.permission !== 'granted') throw new DOMException('Not allowed', 'NotAllowedError')
      if (fake.gone) throw new DOMException('A requested file or directory could not be found', 'NotFoundError')
      platform.writes += 1
      fake.files.set(BACKUP_FILE_NAME, text)
    },
    load: async () => platform.stored,
    save: async (record) => {
      platform.stored = record
    },
    clear: async () => {
      platform.stored = null
    },
  }
  return platform
}

const state = () => useFolderBackupStore.getState()
const written = (folder: FakeFolder) => {
  const text = folder.files.get(BACKUP_FILE_NAME)
  return text === undefined ? null : parseBackup(text)
}

let platform: FakePlatform

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(T0)
  vi.spyOn(console, 'warn').mockImplementation(() => {})
  platform = fakePlatform()
  resetFolderBackupForTests(platform)
  useSheetsStore.setState({ sheets: [KITCHEN, LISBON], activeId: 'kitchen' })
})

afterEach(() => {
  resetFolderBackupForTests()
  vi.useRealTimers()
  vi.restoreAllMocks()
})

describe('folderBackupSupported', () => {
  it('is the presence of the folder picker, not a browser name', () => {
    expect(folderBackupSupported({ showDirectoryPicker: () => {} })).toBe(true)
    expect(folderBackupSupported({})).toBe(false)
    expect(folderBackupSupported({ showDirectoryPicker: undefined })).toBe(false)
  })
})

describe('the backup file', () => {
  it('is the Export all… backup, so Import… restores every sheet from it', () => {
    const text = backupText([KITCHEN, LISBON], T0)
    expect(JSON.parse(text)).toMatchObject({ app: 'jotcalc', kind: 'backup', version: 1, exportedAt: '2026-11-15T10:00:00.000Z' })
    expect(parseBackup(text)).toEqual([KITCHEN, LISBON])
    expect(parseImportFile(text)).toEqual({ kind: 'backup', sheets: [KITCHEN, LISBON] })
  })

  it('has a fingerprint that changes with any sheet and only then', () => {
    expect(sheetsFingerprint([KITCHEN, LISBON])).toBe(sheetsFingerprint([{ ...KITCHEN }, { ...LISBON }]))
    expect(sheetsFingerprint([KITCHEN, LISBON])).not.toBe(
      sheetsFingerprint([{ ...KITCHEN, content: `${KITCHEN.content}\nlabour = $2,730` }, LISBON]),
    )
    expect(sheetsFingerprint([KITCHEN, LISBON])).not.toBe(sheetsFingerprint([KITCHEN]))
  })
})

describe('folder backup', () => {
  it('without the folder picker it is unsupported and never touches storage', async () => {
    platform = fakePlatform(false)
    resetFolderBackupForTests(platform)
    platform.stored = { handle: fakeFolder('Old'), lastWrittenAt: T0 - 1000, fingerprint: null }
    expect(state().status).toBe('unsupported')
    await initFolderBackup()
    expect(state().status).toBe('unsupported')
    expect(state().folderName).toBeNull()
  })

  it('choosing a folder writes every sheet into it at once and remembers the folder', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    expect(state()).toMatchObject({ status: 'on', folderName: 'JotCalc Backups', lastWrittenAt: T0 })
    expect(written(folder)).toEqual([KITCHEN, LISBON])
    expect(platform.stored).toMatchObject({ handle: folder, lastWrittenAt: T0, fingerprint: sheetsFingerprint([KITCHEN, LISBON]) })
  })

  it('cancelling the picker changes nothing', async () => {
    await chooseBackupFolder()
    expect(state().status).toBe('off')
    expect(platform.stored).toBeNull()
    expect(platform.writes).toBe(0)
  })

  it('writes a change 1.5 s after the last one, once, and skips a change that nets out', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    expect(FOLDER_BACKUP_DELAY_MS).toBe(1500)

    const edited = { ...KITCHEN, content: `${KITCHEN.content}\nlabour = 42 h × $65`, updatedAt: T0 + 1000 }
    useSheetsStore.setState({ sheets: [edited, LISBON] })
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(1000)
    scheduleFolderBackup() // a second change restarts the wait
    await vi.advanceTimersByTimeAsync(1499)
    expect(platform.writes).toBe(1)
    await vi.advanceTimersByTimeAsync(1)
    expect(platform.writes).toBe(2)
    expect(written(folder)?.[0].content).toBe('# Kitchen remodel\ncabinets = $8,400\ncounters = $3,150\nlabour = 42 h × $65')

    // Nothing new: no write.
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS)
    expect(platform.writes).toBe(2)
  })

  it('a pending change is written straight away when the page is hidden', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    useSheetsStore.setState({ sheets: [LISBON] })
    scheduleFolderBackup()
    await flushFolderBackup()
    expect(platform.writes).toBe(2)
    expect(written(folder)).toEqual([LISBON])
  })

  it('never writes an empty backup before the sheets have loaded', async () => {
    useSheetsStore.setState({ sheets: [] })
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    expect(platform.writes).toBe(0)
    expect(state()).toMatchObject({ status: 'on', lastWrittenAt: null })
  })

  it('a later visit carries on by itself when the browser still allows the folder', async () => {
    const folder = fakeFolder('JotCalc Backups', 'granted')
    platform.stored = { handle: folder, lastWrittenAt: T0 - 3_600_000, fingerprint: 'older' }
    await initFolderBackup()
    expect(state()).toMatchObject({ status: 'on', folderName: 'JotCalc Backups' })
    expect(folder.requestPermission).not.toHaveBeenCalled()
    // The sheets changed since that backup: written now.
    expect(platform.writes).toBe(1)
    expect(state().lastWrittenAt).toBe(T0)
  })

  it('a later visit with nothing changed does not rewrite the file', async () => {
    const folder = fakeFolder('JotCalc Backups', 'granted')
    platform.stored = { handle: folder, lastWrittenAt: T0 - 3_600_000, fingerprint: sheetsFingerprint([KITCHEN, LISBON]) }
    await initFolderBackup()
    expect(state()).toMatchObject({ status: 'on', lastWrittenAt: T0 - 3_600_000 })
    expect(platform.writes).toBe(0)
  })

  it('a later visit the browser wants to ask about is paused until Allow, then writes what changed', async () => {
    const folder = fakeFolder('JotCalc Backups', 'prompt')
    platform.stored = { handle: folder, lastWrittenAt: T0 - 86_400_000, fingerprint: 'older' }
    await initFolderBackup()
    expect(state()).toMatchObject({ status: 'paused', refused: false, noticeDismissed: false, lastWrittenAt: T0 - 86_400_000 })

    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS * 2)
    expect(platform.writes).toBe(0)

    await allowBackupFolder()
    expect(folder.requestPermission).toHaveBeenCalledWith({ mode: 'readwrite' })
    expect(state().status).toBe('on')
    expect(platform.writes).toBe(1)
    expect(written(folder)).toEqual([KITCHEN, LISBON])
  })

  it('a refused Allow stays paused, says so, and puts the notice away', async () => {
    const folder = fakeFolder('JotCalc Backups', 'prompt')
    folder.answer = 'denied'
    platform.stored = { handle: folder, lastWrittenAt: null, fingerprint: null }
    await initFolderBackup()
    await allowBackupFolder()
    expect(state()).toMatchObject({ status: 'paused', refused: true, noticeDismissed: true })
    expect(platform.writes).toBe(0)

    // Choosing the folder again starts it afresh.
    folder.permission = 'granted'
    platform.picks.push(folder)
    await chooseBackupFolder()
    expect(state()).toMatchObject({ status: 'on', refused: false })
    expect(platform.writes).toBe(1)
  })

  it('a folder that was moved or deleted is Failed, the notice comes back, and the next change tries again', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    useFolderBackupStore.getState().dismissNotice()

    folder.gone = true
    useSheetsStore.setState({ sheets: [LISBON] })
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS)
    expect(state()).toMatchObject({ status: 'failed', lastWrittenAt: T0, noticeDismissed: false })

    folder.gone = false
    vi.setSystemTime(T0 + 60_000)
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS)
    expect(state()).toMatchObject({ status: 'on', lastWrittenAt: T0 + 60_000 + FOLDER_BACKUP_DELAY_MS })
    expect(written(folder)).toEqual([LISBON])
  })

  it('a write the browser refuses mid-visit pauses the backup', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    folder.permission = 'prompt'
    useSheetsStore.setState({ sheets: [LISBON] })
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS)
    expect(state().status).toBe('paused')
  })

  it('turning off forgets the folder and writes nothing more; the last file stays', async () => {
    const folder = fakeFolder('JotCalc Backups')
    platform.picks.push(folder)
    await chooseBackupFolder()
    await turnOffFolderBackup()
    expect(state()).toMatchObject({ status: 'off', folderName: null, lastWrittenAt: null })
    expect(platform.stored).toBeNull()

    useSheetsStore.setState({ sheets: [LISBON] })
    scheduleFolderBackup()
    await vi.advanceTimersByTimeAsync(FOLDER_BACKUP_DELAY_MS)
    expect(platform.writes).toBe(1)
    expect(written(folder)).toEqual([KITCHEN, LISBON])

    // And the next visit starts off.
    resetFolderBackupForTests(platform)
    await initFolderBackup()
    expect(state().status).toBe('off')
  })
})
