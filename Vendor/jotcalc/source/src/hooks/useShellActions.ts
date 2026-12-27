import { useMemo } from 'react'
import type { RefObject } from 'react'
import { flushSync } from 'react-dom'
import type { LedgerApi } from '../components/Ledger'
import type { CommandActions } from '../lib/commands'
import { ImportFileError, parseImportFile, restoreSummary } from '../services/backupRestore'
import type { ImportedFile } from '../services/backupRestore'
import { failureReason } from '../lib/failure'
import { logEvent } from '../services/appLog'
import { deriveSheetTitle, UNTITLED } from '../lib/sheetText'
import { useDocumentStore } from '../state/documentStore'
import * as session from '../state/sheetSession'
import { useThemeStore } from '../state/themeStore'
import { useUiStore } from '../state/uiStore'
import { isPhoneViewport } from './useIsPhone'

type ShellRefs = {
  ledgerApiRef: RefObject<LedgerApi | null>
  filterRef: RefObject<HTMLInputElement | null>
  fileInputRef: RefObject<HTMLInputElement | null>
}

export type ShellActions = {
  /** Everything the command registry can ask for */
  actions: CommandActions
  /** Open a sheet from the list and put the caret on its first line (on a phone, back in the editor) */
  openSheet: (id: string) => void
  /** Phone: the full-screen sheet list in place of the editor */
  showSheets: () => void
  /** Read a chosen file and import it (the hidden file input's change handler) */
  importFile: (file: File) => Promise<void>
  focusEditor: () => void
}

/**
 * The shell's actions: sheet session calls plus the UI around them (focus,
 * the file picker, the confirm before a delete). One stable object, shared by
 * the sidebar, the header, the empty sheet and the keyboard layer.
 *
 * On a phone (below 768px) the screen shows one view at a time, so the
 * actions that name a desktop panel act on its phone counterpart: the
 * sidebar is the full-screen sheet list, and the summary is the sheet the
 * total bar opens. Whatever opens a sheet ends in the editor.
 */
export function useShellActions({ ledgerApiRef, filterRef, fileInputRef }: ShellRefs): ShellActions {
  return useMemo(() => {
    const focusEditor = () => ledgerApiRef.current?.focus()
    const ui = () => useUiStore.getState()
    /** Phone: the editor view, committed before anything puts the caret in it */
    const showEditor = () => {
      if (ui().mobileView !== 'editor') flushSync(() => ui().setMobileView('editor'))
    }
    const showSheets = () => {
      // Put the keyboard away with the editor.
      if (document.activeElement instanceof HTMLElement) document.activeElement.blur()
      ui().setMobileView('sheets')
    }

    const actions: CommandActions = {
      newSheet: async () => {
        try {
          await session.newSheet()
        } catch (error) {
          logEvent('error', 'New sheet failed:', error)
          // A failed save has its own notice, and its advice keeps the edit.
          if (!session.mustSaveFirst()) {
            const { why, next } = failureReason(error)
            window.alert(`Couldn't make a new sheet. ${why} ${next}`)
          }
          return
        }
        showEditor()
        focusEditor()
      },
      focusFilter: () => {
        // The filter lives in the sidebar (on a phone, the sheet list): bring
        // it back first if it is hidden.
        if (isPhoneViewport()) {
          if (ui().mobileView !== 'sheets') flushSync(showSheets)
        } else if (ui().sidebarHidden) flushSync(() => ui().setSidebarHidden(false))
        filterRef.current?.focus()
        filterRef.current?.select()
      },
      openPalette: () => ui().openOverlay('palette'),
      openSettings: (section) => ui().openOverlay('settings', section),
      showTerms: () => ui().openOverlay('disclaimer'),
      reportProblem: () => {
        // The report dialog is a page of its own, over a screenshot of the sheet: let the
        // dialog that opened it unmount first so it is not in the picture.
        ui().closeOverlay()
        window.setTimeout(() => {
          void import('../report/reporter').then((m) => m.reportProblem())
        }, 80)
      },
      toggleSummary: () => {
        if (!isPhoneViewport()) ui().toggleSummary()
        else if (ui().overlay === 'summary-sheet') ui().closeOverlay()
        else ui().openOverlay('summary-sheet')
      },
      toggleSidebar: () => {
        if (!isPhoneViewport()) ui().toggleSidebar()
        else if (ui().mobileView === 'sheets') {
          // Back to the sheet that was open, caret where it was.
          showEditor()
          document.querySelector<HTMLElement>('textarea.ledger-input')?.focus({ preventScroll: true })
        } else showSheets()
      },
      exportSheet: (format) => session.exportSheet(format),
      exportAll: () => session.exportAll(),
      importSheet: () => fileInputRef.current?.click(),
      togglePin: () => {
        void session.togglePin(useDocumentStore.getState().sheetId)
      },
      deleteSheet: async () => {
        const { sheetId, content } = useDocumentStore.getState()
        const name = deriveSheetTitle(content) ?? UNTITLED
        if (!window.confirm(`Delete "${name}"? This cannot be undone.`)) return
        await session.removeSheet(sheetId)
        focusEditor()
      },
      setTheme: (mode) => useThemeStore.getState().setMode(mode),
      copyLineValue: () => {
        ledgerApiRef.current?.copyLineValue()
      },
    }

    return {
      actions,
      focusEditor,
      showSheets,
      openSheet: async (id) => {
        // Only wait when there is something to save: the focus below then stays in the click.
        if (session.mustSaveFirst()) {
          try {
            await session.saveBeforeLeaving()
          } catch {
            return // Stay on the sheet; the notice says why.
          }
        }
        // Commit the new document (and, on a phone, the editor view) before
        // the caret is placed in it.
        flushSync(() => {
          void session.openSheet(id)
          ui().setMobileView('editor')
        })
        focusEditor()
      },
      importFile: async (file) => {
        try {
          const text = await file.text()
          let parsed: ImportedFile
          try {
            parsed = parseImportFile(text)
          } catch (error) {
            if (!(error instanceof ImportFileError)) throw error
            logEvent('warn', 'Import refused:', error.message)
            window.alert(`Couldn't import ${file.name}. ${error.message} ${error.next}`)
            return
          }
          if (parsed.kind === 'backup') {
            const { added, updated, skipped } = await session.restoreBackup(parsed.sheets)
            window.alert(restoreSummary(added, updated, skipped))
          } else {
            await session.importText(parsed.sheet.content, parsed.sheet.name)
          }
          showEditor()
          focusEditor()
        } catch (error) {
          console.warn('Import failed', error)
          const { why, next } = failureReason(error)
          window.alert(`Couldn't import ${file.name}. ${why} ${next}`)
        }
      },
    }
  }, [ledgerApiRef, filterRef, fileInputRef])
}
