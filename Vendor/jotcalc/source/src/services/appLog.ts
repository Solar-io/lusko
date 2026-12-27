import { APP_VERSION } from '../lib/appRelease'
import { saveAs } from './files'

/**
 * The app log: what went wrong on this device, so a person can read it, copy it
 * or download it (Settings > About > App log). It holds warnings, errors and a
 * few events, never sheet text, and is never sent anywhere. It is kept in
 * localStorage so that it survives the reload that usually follows a failure,
 * and in memory for when storage is the thing that failed.
 */

export const APP_LOG_KEY = 'jotcalc-log'
export const APP_LOG_MAX_LINES = 200
const MAX_CHARS = 500

export type LogLevel = 'info' | 'warn' | 'error'

let lines: string[] | null = null

function stored(): string[] {
  try {
    const value: unknown = JSON.parse(localStorage.getItem(APP_LOG_KEY) ?? '[]')
    return Array.isArray(value) ? value.filter((line) => typeof line === 'string') : []
  } catch {
    return []
  }
}

/** Errors by name and message. Other objects are not spelled out: they could hold what was typed. */
function describe(value: unknown): string {
  if (typeof value !== 'object' || value === null) return String(value)
  const { name, message } = value as { name?: unknown; message?: unknown }
  return typeof message === 'string' ? `${String(name ?? 'Error')}: ${message}` : String(value)
}

export function logEvent(level: LogLevel, ...parts: unknown[]): void {
  const text = parts.map(describe).join(' ').replace(/\s+/g, ' ').slice(0, MAX_CHARS)
  lines = [...(lines ?? stored()), `${new Date().toISOString()} ${level.toUpperCase()} ${text}`].slice(-APP_LOG_MAX_LINES)
  try {
    localStorage.setItem(APP_LOG_KEY, JSON.stringify(lines))
  } catch {
    // Storage full or blocked: the lines are still here for this visit.
  }
}

/** The whole log as shown, copied and downloaded. */
export function appLogText(): string {
  const agent = typeof navigator === 'undefined' ? '' : navigator.userAgent
  return [`JotCalc ${APP_VERSION}`, agent, '', ...(lines ?? stored())].join('\n')
}

export function downloadAppLog(): void {
  saveAs(new Blob([appLogText()], { type: 'text/plain' }), 'jotcalc-log.txt')
}

/** Records uncaught errors, unhandled rejections and console warnings and errors. */
export function installAppLog(win: Window & { console: Console }): void {
  logEvent('info', `Started JotCalc ${APP_VERSION}`)
  win.addEventListener('error', (event) => logEvent('error', event.error ?? event.message))
  win.addEventListener('unhandledrejection', (event) => logEvent('error', 'Unhandled:', event.reason))
  for (const level of ['warn', 'error'] as const) {
    const original = win.console[level]
    win.console[level] = (...args: unknown[]) => {
      logEvent(level, ...args)
      original.apply(win.console, args)
    }
  }
}

/** Test seam: forget what is held in memory. */
export function resetAppLogForTests(): void {
  lines = null
}
