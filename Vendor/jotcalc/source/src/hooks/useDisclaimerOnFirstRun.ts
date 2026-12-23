import { useCallback, useEffect, useRef } from 'react'
import { readDisclaimerSeen, writeDisclaimerSeen } from '../lib/disclaimer'
import { useUiStore } from '../state/uiStore'

/**
 * First run: open "About using JotCalc" once. Closing it (Got it, the close button, Esc, the
 * scrim) records that it was seen, so it never opens by itself again; Settings > About reopens
 * it. Returns the close handler for the dialog.
 *
 * When the launch also has release notes to show (an update on a browser that never saw the
 * notice), they follow the notice rather than being lost behind it.
 */
export function useDisclaimerOnFirstRun(releasesPending: boolean): () => void {
  const openedAtLaunch = useRef(false)

  useEffect(() => {
    if (readDisclaimerSeen()) return
    openedAtLaunch.current = true
    useUiStore.getState().openOverlay('disclaimer')
  }, [])

  return useCallback(() => {
    writeDisclaimerSeen()
    const ui = useUiStore.getState()
    if (openedAtLaunch.current && releasesPending) ui.openOverlay('whats-new')
    else ui.closeOverlay()
    openedAtLaunch.current = false
  }, [releasesPending])
}
