import { afterEach, describe, expect, it, vi } from 'vitest'
import {
  createUsageCounter,
  hasCalculatedValue,
  sendUsage,
  track,
  usageAllowed,
  usageBody,
} from '../../src/services/usage'
import type { EngineResponse, LineResult } from '../../src/modules/engine/types'

function results(lines: Partial<LineResult>[]): EngineResponse {
  return {
    lines: lines.map((line, index) => ({ line: index, raw: '', type: 'calc', ...line }) as LineResult),
    runningTotal: 0,
    sections: {},
    timestamp: 0,
  }
}

function stubNavigator(props: Record<string, unknown>) {
  for (const [key, value] of Object.entries(props)) {
    Object.defineProperty(navigator, key, { value, configurable: true })
  }
}

afterEach(() => {
  for (const key of ['sendBeacon']) {
    delete (navigator as unknown as Record<string, unknown>)[key]
  }
  vi.unstubAllGlobals()
})

describe('usageBody', () => {
  it('is the app, event, path and props, with nothing else', () => {
    expect(usageBody('jotcalc', 'calc_run', '/', {})).toBe('{"app":"jotcalc","ev":"calc_run","p":"/","props":{}}')
    expect(usageBody('jotcalc', 'open_app', '/app/', { where: 'app' })).toBe(
      '{"app":"jotcalc","ev":"open_app","p":"/app/","props":{"where":"app"}}',
    )
  })
})

describe('usageAllowed', () => {
  it('honours Do Not Track and nothing else', () => {
    expect(usageAllowed('1')).toBe(false)
    expect(usageAllowed(null)).toBe(true)
    expect(usageAllowed('0')).toBe(true)
  })
})

describe('hasCalculatedValue', () => {
  it('is false with no results and with no calculated line', () => {
    expect(hasCalculatedValue(null)).toBe(false)
    expect(hasCalculatedValue(results([{ type: 'heading' }, { type: 'comment' }, { type: 'empty' }]))).toBe(false)
  })

  it('is false for a calc line that only shows an error', () => {
    expect(hasCalculatedValue(results([{ error: 'Unknown unit' }]))).toBe(false)
  })

  it('is true once one calc line has a number', () => {
    expect(hasCalculatedValue(results([{ type: 'comment' }, { value: 42 }]))).toBe(true)
  })
})

describe('createUsageCounter', () => {
  it('sends open_app once however often the app is opened', () => {
    const send = vi.fn()
    const counter = createUsageCounter(send)
    counter.appOpened()
    counter.appOpened()
    counter.appOpened()
    expect(send).toHaveBeenCalledTimes(1)
    expect(send).toHaveBeenCalledWith('open_app', { where: 'app' })
  })

  it('sends calc_run once however many calculations run', () => {
    const send = vi.fn()
    const counter = createUsageCounter(send)
    counter.calculationRun()
    counter.calculationRun()
    expect(send).toHaveBeenCalledTimes(1)
    expect(send).toHaveBeenCalledWith('calc_run')
  })

  it('counts the two events independently', () => {
    const send = vi.fn()
    const counter = createUsageCounter(send)
    counter.calculationRun()
    counter.appOpened()
    expect(send.mock.calls.map((call) => call[0])).toEqual(['calc_run', 'open_app'])
  })
})

describe('sendUsage', () => {
  it('posts with sendBeacon as text/plain and does not fall back when it accepts the body', () => {
    const beacon = vi.fn(() => true)
    const fetchSpy = vi.fn()
    stubNavigator({ sendBeacon: beacon })
    vi.stubGlobal('fetch', fetchSpy)
    sendUsage('https://stub.test/e', '{"ev":"open_app"}')
    expect(beacon).toHaveBeenCalledWith('https://stub.test/e', '{"ev":"open_app"}')
    expect(fetchSpy).not.toHaveBeenCalled()
  })

  it('falls back to a text/plain keepalive fetch when sendBeacon refuses the body', () => {
    const fetchSpy = vi.fn(() => Promise.resolve(new Response(null, { status: 204 })))
    stubNavigator({ sendBeacon: vi.fn(() => false) })
    vi.stubGlobal('fetch', fetchSpy)
    sendUsage('https://stub.test/e', '{"ev":"calc_run"}')
    expect(fetchSpy).toHaveBeenCalledWith('https://stub.test/e', {
      method: 'POST',
      body: '{"ev":"calc_run"}',
      keepalive: true,
      headers: { 'Content-Type': 'text/plain' },
    })
  })
})

describe('track in the test build', () => {
  it('posts nothing: the test build has no beacon URL', () => {
    const beacon = vi.fn(() => true)
    const fetchSpy = vi.fn()
    stubNavigator({ sendBeacon: beacon })
    vi.stubGlobal('fetch', fetchSpy)
    track('open_app', { where: 'app' })
    track('calc_run')
    expect(beacon).not.toHaveBeenCalled()
    expect(fetchSpy).not.toHaveBeenCalled()
  })
})
