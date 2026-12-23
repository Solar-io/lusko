import { describe, it, expect, beforeEach } from 'vitest'
import { useSheetsStore } from '../../src/state/sheetsStore'
import type { SheetRecord } from '../../src/services/db'

describe('useSheetsStore', () => {
  // NOTE: no phantom `createdAt` — SheetRecord has no such field (it slipped
  // through before because vitest does not type-check).
  const mockSheet1: SheetRecord = {
    id: 'sheet-1',
    name: 'Sheet 1',
    content: 'a = 10',
    favorite: false,
    updatedAt: 1_000,
  }

  const mockSheet2: SheetRecord = {
    id: 'sheet-2',
    name: 'Sheet 2',
    content: 'b = 20',
    favorite: false,
    updatedAt: 2_000,
  }

  const mockSheet3: SheetRecord = {
    id: 'sheet-3',
    name: 'Sheet 3',
    content: 'c = 30',
    favorite: false,
    updatedAt: 3_000,
  }

  beforeEach(() => {
    useSheetsStore.setState({ sheets: [], activeId: null })
  })

  it('initializes with empty sheets', () => {
    const state = useSheetsStore.getState()
    expect(state.sheets).toEqual([])
    expect(state.activeId).toBeNull()
  })

  it('sets sheets array (sorted newest-first)', () => {
    const { setSheets } = useSheetsStore.getState()

    setSheets([mockSheet1, mockSheet2])

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(2)
    // sheet-2 has the newer updatedAt -> renders first
    expect(state.sheets[0].id).toBe('sheet-2')
    expect(state.sheets[1].id).toBe('sheet-1')
  })

  it('sorts sheets by updatedAt descending on setSheets', () => {
    const { setSheets } = useSheetsStore.getState()

    // Handed over oldest-first; the rail must render newest-first.
    setSheets([mockSheet1, mockSheet3, mockSheet2])

    expect(useSheetsStore.getState().sheets.map((s) => s.id)).toEqual([
      'sheet-3',
      'sheet-2',
      'sheet-1',
    ])
  })

  it('sets active sheet id', () => {
    const { setActive } = useSheetsStore.getState()

    setActive('sheet-1')

    const state = useSheetsStore.getState()
    expect(state.activeId).toBe('sheet-1')
  })

  it('upserts new sheet', () => {
    const { upsertSheet } = useSheetsStore.getState()

    upsertSheet(mockSheet1)

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(1)
    expect(state.sheets[0].id).toBe('sheet-1')
    expect(state.activeId).toBe('sheet-1') // New sheet becomes active
  })

  it('upserts existing sheet (update)', () => {
    const { upsertSheet } = useSheetsStore.getState()

    upsertSheet(mockSheet1)

    const updatedSheet: SheetRecord = {
      ...mockSheet1,
      name: 'Updated Sheet 1',
      content: 'a = 100',
    }
    upsertSheet(updatedSheet)

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(1) // Still only one sheet
    expect(state.sheets[0].name).toBe('Updated Sheet 1')
    expect(state.sheets[0].content).toBe('a = 100')
    expect(state.activeId).toBe('sheet-1')
  })

  it('upsert keeps sheets sorted by updatedAt desc (new sheet lands in position)', () => {
    const { setSheets, upsertSheet } = useSheetsStore.getState()

    setSheets([mockSheet3, mockSheet2]) // sheet-3 newest, sheet-2 middle
    upsertSheet(mockSheet1) // oldest of the three -> must NOT be appended at the end

    expect(useSheetsStore.getState().sheets.map((s) => s.id)).toEqual([
      'sheet-3',
      'sheet-2',
      'sheet-1',
    ])
  })

  it('upsert moves a sheet to the top when its updatedAt becomes newest', () => {
    const { setSheets, upsertSheet } = useSheetsStore.getState()

    setSheets([mockSheet3, mockSheet2, mockSheet1])
    // Autosave bumps sheet-1 to newest (4_000) -> it belongs on top now.
    upsertSheet({ ...mockSheet1, content: 'a = 42', updatedAt: 4_000 })

    expect(useSheetsStore.getState().sheets.map((s) => s.id)).toEqual([
      'sheet-1',
      'sheet-3',
      'sheet-2',
    ])
  })

  it('toggles favorite without changing updatedAt or order', () => {
    const { setSheets, toggleFavoriteLocal } = useSheetsStore.getState()

    setSheets([mockSheet3, mockSheet2, mockSheet1])
    const before = useSheetsStore.getState().sheets

    toggleFavoriteLocal('sheet-2', true)

    const after = useSheetsStore.getState().sheets
    // Persisted flag only — favoriting never reorders the rail
    // ("most recently modified first, always") and never touches timestamps.
    expect(after.map((s) => s.id)).toEqual(['sheet-3', 'sheet-2', 'sheet-1'])
    expect(after.map((s) => s.updatedAt)).toEqual(before.map((s) => s.updatedAt))
    expect(after.find((s) => s.id === 'sheet-2')?.favorite).toBe(true)
  })

  it('removes sheet and updates active', () => {
    const { setSheets, setActive, removeSheetLocal } = useSheetsStore.getState()

    setSheets([mockSheet3, mockSheet2])
    setActive('sheet-3')
    removeSheetLocal('sheet-3')

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(1)
    expect(state.sheets[0].id).toBe('sheet-2')
    expect(state.activeId).toBe('sheet-2') // Active moves to remaining sheet
  })

  it('sets activeId to null when removing last sheet', () => {
    const { setSheets, setActive, removeSheetLocal } = useSheetsStore.getState()

    setSheets([mockSheet1])
    setActive('sheet-1')
    removeSheetLocal('sheet-1')

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(0)
    expect(state.activeId).toBeNull()
  })

  it('does not change activeId when removing non-active sheet', () => {
    const { setSheets, setActive, removeSheetLocal } = useSheetsStore.getState()

    setSheets([mockSheet3, mockSheet2])
    setActive('sheet-2')
    removeSheetLocal('sheet-3')

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(1)
    expect(state.activeId).toBe('sheet-2') // Active unchanged
  })

  it('handles removing non-existent sheet', () => {
    const { setSheets, removeSheetLocal } = useSheetsStore.getState()

    setSheets([mockSheet1])
    removeSheetLocal('non-existent-id')

    const state = useSheetsStore.getState()
    expect(state.sheets).toHaveLength(1) // No change
  })
})
