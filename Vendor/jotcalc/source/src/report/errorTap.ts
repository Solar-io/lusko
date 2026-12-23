/**
 * The last few errors the page raised, for a problem report: uncaught errors, unhandled promise
 * rejections and console.error calls. Messages are cut short and never include a sheet's text:
 * only what the browser or the code itself reported.
 */

export interface ErrorEntry {
  at: string
  source: 'error' | 'rejection' | 'console'
  message: string
}

const MAX_ENTRIES = 20
const MAX_MESSAGE = 300

const clip = (text: string): string => (text.length > MAX_MESSAGE ? `${text.slice(0, MAX_MESSAGE)}...` : text)

const describe = (value: unknown): string => {
  if (value instanceof Error) return `${value.name}: ${value.message}`
  if (typeof value === 'string') return value
  try {
    return JSON.stringify(value) ?? String(value)
  } catch {
    return String(value)
  }
}

export class ErrorTap {
  private log: ErrorEntry[] = []

  get entries(): ErrorEntry[] {
    return [...this.log]
  }

  record(source: ErrorEntry['source'], message: string, now: Date = new Date()): void {
    this.log.push({ at: now.toISOString(), source, message: clip(message) })
    if (this.log.length > MAX_ENTRIES) this.log.splice(0, this.log.length - MAX_ENTRIES)
  }

  /** Starts listening on `win` (and its console). Returns the stop function. */
  install(win: Window): () => void {
    const onError = (e: ErrorEvent) => this.record('error', e.message || describe(e.error))
    const onRejection = (e: PromiseRejectionEvent) => this.record('rejection', describe(e.reason))
    win.addEventListener('error', onError)
    win.addEventListener('unhandledrejection', onRejection)
    const target = (win as Window & { console: Console }).console
    const original = target.error
    target.error = (...args: unknown[]) => {
      this.record('console', args.map(describe).join(' '))
      original.apply(target, args)
    }
    return () => {
      win.removeEventListener('error', onError)
      win.removeEventListener('unhandledrejection', onRejection)
      if (target.error !== original) target.error = original
    }
  }
}
