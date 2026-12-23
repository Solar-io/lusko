import { create } from 'zustand'
import type { EngineResponse } from '../modules/engine/types'

type DocumentState = {
  sheetId: string
  sheetName: string
  content: string
  lines: string[]
  results: EngineResponse | null
  isCalculating: boolean
  selectionStart: number
  /** Equal to `selectionStart` when the selection is collapsed (a caret) */
  selectionEnd: number
  /**
   * True while the ledger's textarea has focus. The still-typing rule
   * (lib/errorWording `isPendingLine`) depends on it, and the ledger rows and
   * the summary panel must agree on which line that is.
   */
  editorFocused: boolean
  setSelection: (start: number, end?: number) => void
  setEditorFocused: (focused: boolean) => void
  setSheetName: (name: string) => void
  insertTextAtSelection: (text: string) => void
  deleteCharAtSelection: () => void
  setContent: (value: string) => void
  setResults: (value: EngineResponse) => void
  setIsCalculating: (value: boolean) => void
  setSheet: (id: string, name: string, content: string) => void
}

/**
 * The id the document carries until the boot load has opened a stored sheet
 * (state/sheetSession.ts `bootSession`). While it is set, nothing is known
 * about the sheet yet: the shell shows a neutral editor, not an empty
 * "Untitled" one that the saved sheet would replace a moment later.
 */
export const BOOT_SHEET_ID = 'default'

/** True until the boot load has opened a sheet. */
export const selectBooting = (state: { sheetId: string }): boolean => state.sheetId === BOOT_SHEET_ID

export const useDocumentStore = create<DocumentState>((set) => ({
  sheetId: BOOT_SHEET_ID,
  sheetName: 'Untitled',
  content: '',
  lines: [''],
  results: null,
  isCalculating: false,
  selectionStart: 0,
  selectionEnd: 0,
  editorFocused: false,
  setSelection: (start, end = start) => set({ selectionStart: start, selectionEnd: end }),
  setEditorFocused: (editorFocused) => set({ editorFocused }),
  setSheetName: (sheetName) => set({ sheetName }),
  insertTextAtSelection: (text) =>
    set((state) => {
      const start = state.selectionStart
      const next =
        state.content.slice(0, start) +
        text +
        state.content.slice(start)
      return {
        content: next,
        lines: next.split('\n'),
        selectionStart: start + text.length,
        selectionEnd: start + text.length,
      }
    }),
  deleteCharAtSelection: () =>
    set((state) => {
      const start = state.selectionStart
      if (start === 0) return state
      const next =
        state.content.slice(0, start - 1) +
        state.content.slice(start)
      return {
        content: next,
        lines: next.split('\n'),
        selectionStart: start - 1,
        selectionEnd: start - 1,
      }
    }),
  setContent: (value) => set({ content: value, lines: value.split('\n') }),
  setResults: (results) => set({ results }),
  setIsCalculating: (value) => set({ isCalculating: value }),
  setSheet: (id, name, content) => set({ sheetId: id, sheetName: name, content, lines: content.split('\n') }),
}))
