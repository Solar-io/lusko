import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'

/**
 * ratesStore mirrors the engine's rates metadata. The engine module is
 * mocked: `meta` stands in for its module-level state, and each test decides
 * what a refresh / init does to it.
 */
const engine = vi.hoisted(() => ({
  meta: { updatedAt: null as number | null, stale: false },
  refreshRates: vi.fn<(opts?: { force?: boolean }) => Promise<void>>(),
  initRates: vi.fn<() => Promise<void>>(),
}))

vi.mock('../../src/modules/engine/currencyRates', () => ({
  getRatesMeta: () => engine.meta,
  refreshRates: engine.refreshRates,
  initRates: engine.initRates,
}))

import { useRatesStore } from '../../src/state/ratesStore'

const T0 = 1_790_000_000_000

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(T0)
  engine.meta.updatedAt = null
  engine.meta.stale = false
  engine.refreshRates.mockReset()
  engine.initRates.mockReset()
  useRatesStore.setState({ updatedAt: null, stale: false, refreshing: false, version: 0 })
})

afterEach(() => {
  vi.useRealTimers()
})

describe('useRatesStore', () => {
  it('a successful refresh bumps version and updatedAt; a failed one keeps both', async () => {
    // Success: the engine stamps the time of the fetch.
    engine.refreshRates.mockImplementation(async () => {
      engine.meta.updatedAt = Date.now()
      engine.meta.stale = false
    })
    await useRatesStore.getState().refresh()
    expect(useRatesStore.getState().version).toBe(1)
    expect(useRatesStore.getState().updatedAt).toBe(T0)
    expect(useRatesStore.getState().refreshing).toBe(false)

    // Failure (offline): the engine resolves without touching its metadata.
    vi.setSystemTime(T0 + 60_000)
    engine.refreshRates.mockImplementation(async () => {})
    await useRatesStore.getState().refresh()
    expect(useRatesStore.getState().version).toBe(1)
    expect(useRatesStore.getState().updatedAt).toBe(T0)
    expect(useRatesStore.getState().refreshing).toBe(false)

    // And a later success moves both again.
    vi.setSystemTime(T0 + 120_000)
    engine.refreshRates.mockImplementation(async () => {
      engine.meta.updatedAt = Date.now()
    })
    await useRatesStore.getState().refresh()
    expect(useRatesStore.getState().version).toBe(2)
    expect(useRatesStore.getState().updatedAt).toBe(T0 + 120_000)
    expect(engine.refreshRates).toHaveBeenCalledTimes(3)
  })

  it('refresh skips the quote cache by default and can be told not to', async () => {
    engine.refreshRates.mockResolvedValue(undefined)
    await useRatesStore.getState().refresh()
    expect(engine.refreshRates).toHaveBeenLastCalledWith({ force: true })
    await useRatesStore.getState().refresh({ force: false })
    expect(engine.refreshRates).toHaveBeenLastCalledWith({ force: false })
  })

  it('is "refreshing" while the request is in flight and ignores a second call', async () => {
    let finish: () => void = () => {}
    engine.refreshRates.mockImplementation(
      () =>
        new Promise<void>((resolve) => {
          finish = resolve
        }),
    )
    const first = useRatesStore.getState().refresh()
    expect(useRatesStore.getState().refreshing).toBe(true)
    await useRatesStore.getState().refresh()
    expect(engine.refreshRates).toHaveBeenCalledTimes(1)
    finish()
    await first
    expect(useRatesStore.getState().refreshing).toBe(false)
  })

  it('init mirrors a loaded snapshot as stale and recomputes; with no snapshot nothing changes', async () => {
    engine.initRates.mockImplementation(async () => {})
    await useRatesStore.getState().init()
    expect(useRatesStore.getState()).toMatchObject({ updatedAt: null, stale: false, version: 0 })

    engine.initRates.mockImplementation(async () => {
      engine.meta.updatedAt = T0 - 3_600_000
      engine.meta.stale = true
    })
    await useRatesStore.getState().init()
    expect(useRatesStore.getState()).toMatchObject({ updatedAt: T0 - 3_600_000, stale: true, version: 1 })
  })
})
