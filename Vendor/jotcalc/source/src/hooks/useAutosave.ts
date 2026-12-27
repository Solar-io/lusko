import { useEffect, useState } from 'react'
import { useDocumentStore } from '../state/documentStore'
import { hasUnsavedChanges, saveIfChanged } from '../state/sheetSession'
import type { SaveState } from '../lib/saveStatus'
import { failureReason } from '../lib/failure'
import type { Failure } from '../lib/failure'
import { hasCalculatedValue, usage } from '../services/usage'

/** Quiet time after the last keystroke before the sheet is written. */
const AUTOSAVE_DELAY_MS = 400

/**
 * Autosave for the open sheet, plus the two inputs of the status bar's save
 * line (B4, phase 5): the save state and whether the device is online.
 *
 * Writes go through `saveIfChanged`, which compares the document with what
 * storage already holds, so opening a sheet never saves it. The document is
 * watched with a store subscription rather than an effect per keystroke, and
 * a pending save is flushed when the page is hidden (tab switch, close).
 */
export function useAutosave(): { saveState: SaveState; saveFailure: Failure | null; online: boolean } {
  const [saveState, setSaveState] = useState<SaveState>('saved')
  const [failure, setFailure] = useState<Failure | null>(null)
  const [online, setOnline] = useState(() => (typeof navigator === 'undefined' ? true : navigator.onLine))

  useEffect(() => {
    let timer: number | undefined
    // A real edit (not opening a sheet) is waiting to be saved.
    let edited = false

    const save = () => {
      window.clearTimeout(timer)
      timer = undefined
      const wasEdited = edited
      edited = false
      saveIfChanged().then(
        () => {
          setSaveState(hasUnsavedChanges() ? 'saving' : 'saved')
          // The engine has re-evaluated by now (its effect runs after the edit renders),
          // so the results here are the ones the user just typed.
          if (wasEdited && hasCalculatedValue(useDocumentStore.getState().results)) usage.calculationRun()
        },
        (error) => {
          setFailure(failureReason(error))
          setSaveState('error')
        },
      )
    }

    const unsubscribe = useDocumentStore.subscribe((state, previous) => {
      if (
        state.content === previous.content &&
        state.sheetId === previous.sheetId &&
        state.sheetName === previous.sheetName
      ) {
        return
      }
      window.clearTimeout(timer)
      if (!hasUnsavedChanges()) {
        timer = undefined
        setSaveState('saved')
        return
      }
      edited = true
      setSaveState('saving')
      timer = window.setTimeout(save, AUTOSAVE_DELAY_MS)
    })

    const flushWhenHidden = () => {
      if (document.visibilityState === 'hidden' && timer !== undefined) save()
    }
    document.addEventListener('visibilitychange', flushWhenHidden)

    return () => {
      unsubscribe()
      document.removeEventListener('visibilitychange', flushWhenHidden)
      window.clearTimeout(timer)
    }
  }, [])

  useEffect(() => {
    const goOnline = () => setOnline(true)
    const goOffline = () => setOnline(false)
    window.addEventListener('online', goOnline)
    window.addEventListener('offline', goOffline)
    return () => {
      window.removeEventListener('online', goOnline)
      window.removeEventListener('offline', goOffline)
    }
  }, [])

  return { saveState, saveFailure: saveState === 'error' ? failure : null, online }
}
