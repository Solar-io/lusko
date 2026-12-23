import { create } from 'zustand'
import type { SheetRecord } from '../services/db'

const byUpdatedDesc = (a: SheetRecord, b: SheetRecord) => b.updatedAt - a.updatedAt

export type SheetsState = {
  sheets: SheetRecord[]
  activeId: string | null
  setSheets: (sheets: SheetRecord[]) => void
  setActive: (id: string) => void
  upsertSheet: (sheet: SheetRecord) => void
  toggleFavoriteLocal: (id: string, value: boolean) => void
  removeSheetLocal: (id: string) => void
}

export const useSheetsStore = create<SheetsState>((set) => ({
  sheets: [],
  activeId: null,
  // The rail renders `updatedAt` desc ALWAYS — the sort lives here so every
  // mutation path (load, autosave upsert, new sheet) enforces it, not just the
  // service layer (redesign fix: the old upsert appended new sheets at the end).
  setSheets: (sheets) => set({ sheets: [...sheets].sort(byUpdatedDesc) }),
  setActive: (activeId) => set({ activeId }),
  upsertSheet: (sheet) =>
    set((state) => {
      const existing = state.sheets.find((s) => s.id === sheet.id)
      const sheets = existing
        ? state.sheets.map((s) => (s.id === sheet.id ? { ...s, ...sheet } : s))
        : [...state.sheets, sheet]
      return { sheets: [...sheets].sort(byUpdatedDesc), activeId: sheet.id }
    }),
  // Favorites are a persisted flag with NO sort effect — most recently
  // modified first, always.
  toggleFavoriteLocal: (id, value) =>
    set((state) => ({
      sheets: state.sheets.map((sheet) =>
        sheet.id === id ? { ...sheet, favorite: value } : sheet,
      ),
    })),
  removeSheetLocal: (id) =>
    set((state) => {
      const sheets = state.sheets.filter((sheet) => sheet.id !== id)
      const activeId = state.activeId === id ? sheets[0]?.id ?? null : state.activeId
      return { sheets, activeId }
    }),
}))
