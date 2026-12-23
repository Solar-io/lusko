// Modified by Lusko on 2026-12-22: no automatic refresh while Lusko has live rates off.
import { useEffect } from 'react'
import { liveRatesOn } from '../lib/luskoLiveRates'
import { useRatesStore } from '../state/ratesStore'

const HOURLY = 60 * 60 * 1000

/**
 * Exchange rates for the session: the offline snapshot first (so conversions
 * work with no network), then a refresh now and every hour. Everything goes
 * through `ratesStore`, whose `version` makes visible values recompute.
 * Automatic refreshes respect the 6-hour quote cache; "Refresh now" in
 * Settings (phase 6) forces one. Failures are silent by design.
 */
export function useRates(): void {
  useEffect(() => {
    const { init, refresh } = useRatesStore.getState()
    const refreshIfOn = () => {
      if (liveRatesOn()) void refresh({ force: false })
    }
    void init().then(refreshIfOn)
    const interval = window.setInterval(refreshIfOn, HOURLY)
    return () => window.clearInterval(interval)
  }, [])
}
