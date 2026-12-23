import { afterEach, describe, expect, it, vi } from 'vitest'
import { MemoryOutboxStore, Outbox } from '@jotcalc/reporter'
import { reportSettingsFromEnv } from '../../report-env'
import { ErrorTap } from '../../src/report/errorTap'
import { JotCalcReporter, REPORT_CATEGORIES, sharedUploadSettings } from '../../src/report/reporter'
import { reportSettings } from '../../src/report/settings'
import type { ReportSettings } from '../../src/report/settings'

const HMAC = 'ab'.repeat(32)
const ALL = {
  JOTCALC_REPORT_ENDPOINT: 'https://reports.example.test/v1/reports',
  JOTCALC_REPORT_PUBKEY: 'cHVibGljLWtleS1wbGFjZWhvbGRlci0zMi1ieXRlcyE=',
  JOTCALC_REPORT_KEY_ID: '7',
  JOTCALC_REPORT_HMAC: HMAC,
}

const SETTINGS: ReportSettings = {
  endpoint: ALL.JOTCALC_REPORT_ENDPOINT,
  publicKey: ALL.JOTCALC_REPORT_PUBKEY,
  keyId: 7,
  signingKey: HMAC,
}

afterEach(() => {
  document.body.innerHTML = ''
  vi.restoreAllMocks()
})

describe('reportSettingsFromEnv', () => {
  it('reads all four settings', () => {
    expect(reportSettingsFromEnv(ALL)).toEqual(SETTINGS)
  })

  it('is null with no settings at all', () => {
    expect(reportSettingsFromEnv({})).toBeNull()
  })

  it.each(Object.keys(ALL))('is null when %s is missing', (name) => {
    const env: Record<string, string> = { ...ALL }
    delete env[name]
    expect(reportSettingsFromEnv(env)).toBeNull()
  })

  it('is null when a value is blank, a key ID is out of range, or the signing key is malformed', () => {
    expect(reportSettingsFromEnv({ ...ALL, JOTCALC_REPORT_ENDPOINT: '   ' })).toBeNull()
    expect(reportSettingsFromEnv({ ...ALL, JOTCALC_REPORT_KEY_ID: '0' })).toBeNull()
    expect(reportSettingsFromEnv({ ...ALL, JOTCALC_REPORT_KEY_ID: '256' })).toBeNull()
    expect(reportSettingsFromEnv({ ...ALL, JOTCALC_REPORT_KEY_ID: 'seven' })).toBeNull()
    expect(reportSettingsFromEnv({ ...ALL, JOTCALC_REPORT_HMAC: 'abc' })).toBeNull()
  })

  it('a build made without the variables has no settings', () => {
    expect(reportSettings()).toBeNull()
  })
})

describe('sharedUploadSettings', () => {
  it('passes all four settings, or none', () => {
    expect(sharedUploadSettings(SETTINGS)).toEqual({
      endpoint: ALL.JOTCALC_REPORT_ENDPOINT,
      publicKey: ALL.JOTCALC_REPORT_PUBKEY,
      keyId: 7,
      signingKey: HMAC,
    })
    expect(sharedUploadSettings(null)).toEqual({})
  })
})

function makeReporter(settings: ReportSettings | null) {
  const fetchSpy = vi.fn()
  const errors = new ErrorTap()
  const reporter = new JotCalcReporter({
    win: window,
    settings,
    errors,
    capture: () => Promise.reject(new Error('no screenshot in a test')),
    shared: { fetch: fetchSpy as unknown as typeof fetch, outbox: new Outbox(new MemoryOutboxStore()), doc: document },
  })
  return { reporter, fetchSpy, errors }
}

describe('the reporter without settings', () => {
  it('cannot upload and makes no network request, even when asked to flush', async () => {
    const { reporter, fetchSpy } = makeReporter(null)
    expect(reporter.canUpload).toBe(false)
    expect(reporter.shared.canUpload).toBe(false)
    expect(await reporter.shared.flushOutbox({ force: true })).toBeNull()
    expect(fetchSpy).not.toHaveBeenCalled()
  })

  it('is unavailable: opening does nothing, no dialog appears and nothing is sent', async () => {
    const { reporter, fetchSpy } = makeReporter(null)
    expect(await reporter.shared.open()).toBeNull()
    reporter.open()
    await Promise.resolve()
    expect(document.querySelector('.rpt')).toBeNull()
    expect(fetchSpy).not.toHaveBeenCalled()
  })
})

describe('the reporter with settings', () => {
  it('shows one Send action plus Cancel, and the optional email field', async () => {
    const { reporter } = makeReporter(SETTINGS)
    expect(reporter.canUpload).toBe(true)
    await reporter.shared.open()
    const buttons = [...document.querySelectorAll('.rpt button')].map((b) => b.textContent)
    expect(buttons.filter((t) => ['Send', 'Cancel'].includes(t ?? ''))).toEqual(['Send', 'Cancel'])
    expect(buttons.join(' ')).not.toMatch(/copy report|github/i)
    expect(document.querySelectorAll('.rpt button[data-action="send"]')).toHaveLength(1)
    expect(document.querySelector('.rpt input[name="email"]')).not.toBeNull()
    expect(document.querySelector('.rpt')?.textContent).toContain('Email (optional)')
    // the context is shown with its values before Send
    const shown = document.querySelector('.rpt-attached details pre')?.textContent ?? ''
    expect(shown).toContain(`"app": "jotcalc"`)
    expect(shown).toContain('"recentErrors": []')
  })

  it('carries the drop box app name and the category list', () => {
    const { reporter } = makeReporter(SETTINGS)
    expect(reporter.config.app).toBe('jotcalc')
    expect(reporter.config.categories).toBe(REPORT_CATEGORIES)
    expect('githubRepo' in reporter.config).toBe(false)
  })
})

describe('the report context', () => {
  it('names the version, platform and recent errors, and nothing from a sheet', async () => {
    const { reporter, errors } = makeReporter(SETTINGS)
    errors.record('error', 'boom', new Date('2026-11-25T10:00:00Z'))
    const context = await reporter.config.collectContext!()
    expect(Object.keys(context).sort()).toEqual(
      ['app', 'language', 'online', 'platform', 'recentErrors', 'userAgent', 'version', 'viewport'].sort(),
    )
    expect(context.app).toBe('jotcalc')
    expect(context.recentErrors).toEqual([{ at: '2026-11-25T10:00:00.000Z', source: 'error', message: 'boom' }])
  })
})

describe('ErrorTap', () => {
  it('keeps the last 20 errors and cuts long messages', () => {
    const tap = new ErrorTap()
    for (let i = 0; i < 25; i++) tap.record('console', `e${i}`)
    tap.record('console', 'x'.repeat(500))
    expect(tap.entries).toHaveLength(20)
    expect(tap.entries[0]!.message).toBe('e6')
    expect(tap.entries[19]!.message).toBe(`${'x'.repeat(300)}...`)
  })

  it('records uncaught errors, rejections and console.error, and restores console.error on stop', () => {
    const tap = new ErrorTap()
    const original = console.error
    const quiet = vi.fn()
    console.error = quiet
    const stop = tap.install(window)
    try {
      window.dispatchEvent(new ErrorEvent('error', { message: 'bad thing' }))
      const rejection = new Event('unhandledrejection') as Event & { reason: unknown }
      rejection.reason = new TypeError('nope')
      window.dispatchEvent(rejection)
      console.error('while saving', 42)
      expect(tap.entries.map((e) => [e.source, e.message])).toEqual([
        ['error', 'bad thing'],
        ['rejection', 'TypeError: nope'],
        ['console', 'while saving 42'],
      ])
      expect(quiet).toHaveBeenCalledWith('while saving', 42)
    } finally {
      stop()
      expect(console.error).toBe(quiet)
      console.error = original
    }
  })
})
