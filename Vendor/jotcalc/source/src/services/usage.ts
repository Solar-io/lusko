/**
 * Anonymous usage counts: a cookie-free event beacon (URL from JOTCALC_BEACON_URL
 * at build time, see README "Network requests and privacy").
 *
 * An event is a name and a few short labels. It carries no cookie, and nothing
 * typed: no sheet text, names, or line content. Off under Do Not Track, and in
 * any build made without a beacon URL (`__BEACON_URL__` is empty), which covers
 * dev, test and e2e builds.
 */

import type { EngineResponse } from '../modules/engine/types'

declare const __BEACON_URL__: string
declare const __BEACON_APP__: string

export type UsageProps = Record<string, string>

/** True when at least one line of the sheet evaluated to a number. */
export function hasCalculatedValue(results: EngineResponse | null): boolean {
  return results?.lines.some((line) => line.type === 'calc' && typeof line.value === 'number' && !line.error) ?? false
}

/** True in a build made with a usage endpoint (JOTCALC_BEACON_URL); any other build sends nothing. */
export function beaconConfigured(): boolean {
  return Boolean(__BEACON_URL__)
}

/** Do Not Track is the only switch honoured here. */
export function usageAllowed(doNotTrack: string | null): boolean {
  return doNotTrack !== '1'
}

/** The JSON body the beacon accepts: `{app, ev, p, props}`. `p` is the path only. */
export function usageBody(app: string, ev: string, pathname: string, props: UsageProps = {}): string {
  return JSON.stringify({ app, ev, p: pathname, props })
}

/**
 * Posts one event. text/plain keeps the request "simple" (no CORS preflight) and
 * sendBeacon survives page unload; fetch is the fallback where sendBeacon refuses.
 */
export function sendUsage(url: string, body: string): void {
  try {
    if (navigator.sendBeacon?.(url, body)) return
    void fetch(url, {
      method: 'POST',
      body,
      keepalive: true,
      headers: { 'Content-Type': 'text/plain' },
    }).catch(() => {})
  } catch {
    // Counting never gets in the way of the app.
  }
}

/** Records one event if this build has a beacon and the visitor has not opted out. */
export function track(ev: string, props: UsageProps = {}): void {
  if (!__BEACON_URL__ || !usageAllowed(navigator.doNotTrack)) return
  sendUsage(__BEACON_URL__, usageBody(__BEACON_APP__, ev, location.pathname, props))
}

/**
 * The two counts the app records, each at most once per page load, so one
 * person working in a sheet is one count rather than one per keystroke.
 */
export function createUsageCounter(send: (ev: string, props?: UsageProps) => void) {
  let opened = false
  let calculated = false
  return {
    /** The app has loaded. */
    appOpened(): void {
      if (opened) return
      opened = true
      send('open_app', { where: 'app' })
    },
    /** The visitor edited a sheet and it now holds at least one calculated value. */
    calculationRun(): void {
      if (calculated) return
      calculated = true
      send('calc_run')
    },
  }
}

export const usage = createUsageCounter((ev, props) => track(ev, props))
