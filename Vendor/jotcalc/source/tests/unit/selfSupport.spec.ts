import { beforeEach, describe, expect, it } from 'vitest'
import { failureReason } from '../../src/lib/failure'
import { APP_LOG_KEY, APP_LOG_MAX_LINES, appLogText, logEvent, resetAppLogForTests } from '../../src/services/appLog'
import { parseBackup } from '../../src/services/backupRestore'
import { migrateLegacyLocalStorage } from '../../src/services/legacyMigration'

function fakeStorage(initial: Record<string, string> = {}): Storage {
  const data = new Map(Object.entries(initial))
  return {
    getItem: (key: string) => data.get(key) ?? null,
    setItem: (key: string, value: string) => void data.set(key, String(value)),
    removeItem: (key: string) => void data.delete(key),
    clear: () => data.clear(),
    key: (index: number) => [...data.keys()][index] ?? null,
    get length() {
      return data.size
    },
  }
}

describe('failureReason', () => {
  it('names a full disk, even when Dexie wraps the error', () => {
    expect(failureReason({ name: 'AbortError', inner: { name: 'QuotaExceededError' } })).toEqual({
      why: 'This browser is out of storage space.',
      next: 'Free up space on the device, then reload the page.',
    })
  })

  it('names blocked storage and a newer version', () => {
    expect(failureReason({ name: 'OpenFailedError', inner: { name: 'SecurityError' } }).why).toBe(
      'The browser is blocking storage for this site.',
    )
    expect(failureReason({ name: 'VersionError' }).next).toBe('Reload the page to get the latest version.')
  })

  it('says an insecure page is the cause when randomUUID is missing', () => {
    expect(failureReason(new TypeError('crypto.randomUUID is not a function'))).toEqual({
      why: 'JotCalc needs a secure connection, and this page was opened without one.',
      next: 'Open it at an https address, or on localhost.',
    })
  })

  it('names storage the browser cannot read', () => {
    expect(failureReason({ name: 'OpenFailedError', inner: { name: 'UnknownError' } }).why).toBe(
      'The browser could not read or write its storage.',
    )
  })

  it('names the browser error when it knows no better', () => {
    expect(failureReason({ name: 'OpenFailedError', inner: { name: 'DataError' } }).why).toBe(
      'The browser reported an error (DataError).',
    )
    expect(failureReason(undefined).why).toBe('The browser reported an error (unknown).')
  })
})

describe('app log', () => {
  beforeEach(() => {
    Object.defineProperty(globalThis, 'localStorage', { value: fakeStorage(), configurable: true })
    resetAppLogForTests()
  })

  it('keeps errors by name and message, and survives a reload', () => {
    logEvent('error', 'Save failed:', new TypeError('boom'))
    resetAppLogForTests()
    expect(appLogText()).toMatch(/Z ERROR Save failed: TypeError: boom$/)
  })

  it('does not spell out other objects', () => {
    logEvent('warn', 'Bad row', { content: 'rent = 1200' })
    expect(appLogText()).not.toContain('rent = 1200')
  })

  it('keeps only the newest lines', () => {
    for (let i = 0; i < APP_LOG_MAX_LINES + 5; i += 1) logEvent('info', `line-${i};`)
    const kept = JSON.parse(localStorage.getItem(APP_LOG_KEY)!) as string[]
    expect(kept).toHaveLength(200)
    expect(kept[0]).toContain('line-5;')
    expect(kept[199]).toContain('line-204;')
  })

  it('still has the lines when storage refuses the write', () => {
    localStorage.setItem = () => {
      throw new Error('full')
    }
    logEvent('error', 'kept in memory')
    expect(appLogText()).toContain('ERROR kept in memory')
  })
})

describe('after Start clean', () => {
  it('no setting is copied from the earlier names', () => {
    const storage = fakeStorage({ 'solve-theme-v4': 'dark', 'solve-ui-v1': 'ui', 'jotcalc-started-clean': '1' })
    migrateLegacyLocalStorage(storage)
    expect(storage.getItem('jotcalc-theme-v4')).toBeNull()
    expect(storage.getItem('jotcalc-ui-v1')).toBeNull()
  })
})

describe('a refused backup', () => {
  it('from a later version says to reload, not to choose another file', () => {
    expect(() => parseBackup('{"app":"jotcalc","kind":"backup","version":2,"sheets":[]}')).toThrow(
      expect.objectContaining({
        next: 'Nothing was imported. Reload the page to get the latest version, then import it again.',
      }),
    )
  })
})
