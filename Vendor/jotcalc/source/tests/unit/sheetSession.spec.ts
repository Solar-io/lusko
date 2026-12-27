import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import Dexie from 'dexie'
import { db } from '../../src/services/db'
import type { SheetRecord } from '../../src/services/db'
import { useDocumentStore } from '../../src/state/documentStore'
import { useSheetsStore } from '../../src/state/sheetsStore'
import {
  bootSession,
  importText,
  newSheet,
  restoreBackup,
  OPEN_SHEET_KEY,
  openSheet,
  removeSheet,
  resetSessionForTests,
  saveIfChanged,
  togglePin,
} from '../../src/state/sheetSession'

/**
 * sheetSession against a real (fake-indexeddb) Dexie database: what gets
 * written, when, and which sheet ends up open. Only `Date` is faked, so every
 * `updatedAt` below is a literal the test chose, never the real clock.
 */

async function resetAll() {
  db.close()
  await Dexie.delete('jotcalc-db')
  await db.open()
  resetSessionForTests()
  // Which sheet was open is remembered per device (OPEN_SHEET_KEY): each test
  // starts on a device that has never opened one.
  localStorage.clear()
  useSheetsStore.setState({ sheets: [], activeId: null })
  useDocumentStore.setState({
    sheetId: 'default',
    sheetName: 'Untitled',
    content: '',
    lines: [''],
    results: null,
    selectionStart: 0,
    selectionEnd: 0,
  })
}

/** Type into the open sheet the way the ledger does (content, then the name it implies). */
function edit(content: string, name: string) {
  const doc = useDocumentStore.getState()
  doc.setContent(content)
  doc.setSheetName(name)
}

const stored = (id: string) => db.sheets.get(id)

beforeEach(async () => {
  await resetAll()
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(50_000))
})

afterEach(() => {
  vi.useRealTimers()
})

describe('sheetSession', () => {
  it('opening a sheet does not save it or change updatedAt', async () => {
    const seeded: SheetRecord[] = [
      { id: 'trip', name: 'Trip', content: '# Trip\nnights = 6', updatedAt: 1_000, favorite: false },
      // Stored under a name it no longer has a # line for: it opens as Untitled.
      { id: 'legacy', name: 'Old budget', content: 'rent = $2,150', updatedAt: 2_000, favorite: false },
    ]
    await db.sheets.bulkPut(seeded)

    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('legacy')
    expect(useDocumentStore.getState().sheetName).toBe('Untitled')

    expect(await openSheet('trip')).toBe(true)
    expect(await saveIfChanged()).toBe('unchanged')
    expect(await openSheet('legacy')).toBe(true)
    expect(await saveIfChanged()).toBe('unchanged')

    expect(await stored('trip')).toEqual(seeded[0])
    expect(await stored('legacy')).toEqual(seeded[1])

    // The guard is not "never save": an edit is written, stamped with now.
    edit('rent = $2,150\nrent × 12', 'Untitled')
    expect(await saveIfChanged()).toBe('saved')
    expect((await stored('legacy'))?.updatedAt).toBe(50_000)
    expect((await stored('legacy'))?.content).toBe('rent = $2,150\nrent × 12')
    expect((await stored('trip'))?.updatedAt).toBe(1_000)
  })

  it('import fills an empty active sheet, otherwise creates a new one', async () => {
    await bootSession() // first run: one empty sheet
    const blankId = useDocumentStore.getState().sheetId
    expect(await db.sheets.count()).toBe(1)

    // No # line in the file: the file name becomes the title line.
    const first = await importText('﻿rent = 2150\r\nrent * 12\r\n', 'costs.txt')
    expect(first).toEqual({ id: blankId, created: false })
    expect(await db.sheets.count()).toBe(1)
    expect(useDocumentStore.getState().sheetId).toBe(blankId)
    expect(useDocumentStore.getState().content).toBe('# costs\nrent = 2,150\nrent × 12')
    expect(useDocumentStore.getState().sheetName).toBe('costs')
    expect((await stored(blankId))?.content).toBe('# costs\nrent = 2,150\nrent × 12')

    // The open sheet has content now, so the next import is a sheet of its own.
    const second = await importText('# Trip\nnights = 6', 'whatever.md')
    expect(second.created).toBe(true)
    expect(second.id).not.toBe(blankId)
    expect(await db.sheets.count()).toBe(2)
    expect(useDocumentStore.getState().sheetId).toBe(second.id)
    expect(useDocumentStore.getState().sheetName).toBe('Trip')
    expect((await stored(second.id))?.content).toBe('# Trip\nnights = 6')
    expect((await stored(blankId))?.content).toBe('# costs\nrent = 2,150\nrent × 12')
  })

  it('deleting the last sheet leaves one empty sheet open', async () => {
    await db.sheets.put({ id: 'only', name: 'Only', content: '# Only\n2 + 3', updatedAt: 1_000 })
    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('only')

    await removeSheet('only')

    expect(await stored('only')).toBeUndefined()
    const rows = await db.sheets.toArray()
    expect(rows).toHaveLength(1)
    expect(rows[0].id).not.toBe('only')
    expect(rows[0].content).toBe('')
    expect(useSheetsStore.getState().sheets.map((sheet) => sheet.id)).toEqual([rows[0].id])
    expect(useDocumentStore.getState().sheetId).toBe(rows[0].id)
    expect(useDocumentStore.getState().content).toBe('')
    // And the deleted sheet cannot be written back by a late save.
    expect(await saveIfChanged()).toBe('unchanged')
    expect(await stored('only')).toBeUndefined()
  })

  it('an edit saved after pinning keeps the pin', async () => {
    await db.sheets.put({ id: 'budget', name: 'Budget', content: '# Budget', updatedAt: 1_000, favorite: false, folder: 'Unsorted' })
    await bootSession()

    expect(await togglePin('budget')).toBe(true)
    expect((await stored('budget'))?.favorite).toBe(true)
    // Pinning is not an edit: it does not reorder by time.
    expect((await stored('budget'))?.updatedAt).toBe(1_000)

    edit('# Budget\nrent = $2,150', 'Budget')
    expect(await saveIfChanged()).toBe('saved')
    expect(await stored('budget')).toEqual({
      id: 'budget',
      name: 'Budget',
      content: '# Budget\nrent = $2,150',
      updatedAt: 50_000,
      favorite: true,
      folder: 'Unsorted',
    })
  })

  it('switching sheets saves an unsaved edit to the sheet it was made on', async () => {
    await db.sheets.bulkPut([
      { id: 'a', name: 'A', content: '# A', updatedAt: 1_000 },
      { id: 'b', name: 'B', content: '# B', updatedAt: 2_000 },
    ])
    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('b')

    // Typed, and the sheet switched before the autosave delay ran out.
    edit('# B\n2 + 3', 'B')
    await openSheet('a')
    expect(useDocumentStore.getState().content).toBe('# A')

    await vi.waitFor(async () => expect((await stored('b'))?.content).toBe('# B\n2 + 3'))
    expect((await stored('b'))?.name).toBe('B')
    expect((await stored('a'))?.content).toBe('# A')
    expect((await stored('a'))?.updatedAt).toBe(1_000)
  })

  it('stays on the sheet when its edit cannot be saved, however the editor would be replaced', async () => {
    await db.sheets.bulkPut([
      { id: 'a', name: 'A', content: '# A', updatedAt: 1_000 },
      { id: 'b', name: 'B', content: '# B', updatedAt: 2_000 },
    ])
    await bootSession()
    edit('# B\nunsaved', 'B')
    const put = vi.spyOn(db.sheets, 'put').mockRejectedValue(new Error('full'))

    // The autosave is already writing (and about to fail) when the person clicks away.
    const autosave = saveIfChanged().catch(() => 'failed')
    expect(await openSheet('a')).toBe(false)
    expect(await autosave).toBe('failed')
    expect(await openSheet('a')).toBe(false)
    await expect(newSheet()).rejects.toThrow('full')
    await expect(importText('# C', 'c.json')).rejects.toThrow('full')
    await expect(restoreBackup([{ id: 'c', name: 'C', content: '# C', updatedAt: 3_000 }])).rejects.toThrow('full')

    expect(useDocumentStore.getState().sheetId).toBe('b')
    expect(useDocumentStore.getState().content).toBe('# B\nunsaved')

    // Storage works again: the switch saves first, then goes.
    put.mockRestore()
    expect(await openSheet('a')).toBe(true)
    expect((await stored('b'))?.content).toBe('# B\nunsaved')
  })

  it('a reload reopens the sheet that was open, not the newest one; a deleted one falls back to the newest', async () => {
    await db.sheets.bulkPut([
      { id: 'older', name: 'Older', content: '# Older', updatedAt: 1_000 },
      { id: 'newer', name: 'Newer', content: '# Newer', updatedAt: 2_000 },
    ])
    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('newer')
    expect(await openSheet('older')).toBe(true)
    expect(localStorage.getItem(OPEN_SHEET_KEY)).toBe('older')

    // Reload: the stores start empty, storage is what it was.
    resetSessionForTests()
    useSheetsStore.setState({ sheets: [], activeId: null })
    useDocumentStore.setState({ sheetId: 'default', content: '', lines: [''] })
    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('older')
    expect(useDocumentStore.getState().content).toBe('# Older')

    // The remembered sheet is gone: the newest one opens.
    localStorage.setItem(OPEN_SHEET_KEY, 'deleted-elsewhere')
    resetSessionForTests()
    useSheetsStore.setState({ sheets: [], activeId: null })
    useDocumentStore.setState({ sheetId: 'default', content: '', lines: [''] })
    await bootSession()
    expect(useDocumentStore.getState().sheetId).toBe('newer')
  })
})
