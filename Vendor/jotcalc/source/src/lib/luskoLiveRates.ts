// Added by Lusko on 2026-12-22 (AGPL-3.0-only), for the copy of JotCalc that Lusko carries.
import { useSyncExternalStore } from 'react'

/** Lusko sets `window.__luskoLiveRates` from its own setting and fires this when the setting changes. */
export const LIVE_RATES_EVENT = 'lusko:live-rates'

declare global {
  interface Window {
    __luskoLiveRates?: boolean
  }
}

/** False only when Lusko says live rates are turned off. Lusko blocks the requests itself either way. */
export function liveRatesOn(): boolean {
  return window.__luskoLiveRates !== false
}

function subscribe(changed: () => void): () => void {
  window.addEventListener(LIVE_RATES_EVENT, changed)
  return () => window.removeEventListener(LIVE_RATES_EVENT, changed)
}

export function useLiveRatesOn(): boolean {
  return useSyncExternalStore(subscribe, liveRatesOn)
}
