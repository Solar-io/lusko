import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { fetchFiatQuote, fetchCryptoQuote, fetchCryptoQuotes, convertAmount, clearRateCache } from '../../src/modules/conversions/currency'
import { currencyRates, getRatesMeta, initRates, refreshRates } from '../../src/modules/engine/currencyRates'
import { db } from '../../src/services/db'

const originalFetch = global.fetch

function mockFetchOnce(payload: unknown) {
  return vi.fn().mockResolvedValue({ ok: true, json: async () => payload })
}

beforeEach(async () => {
  await db.rates?.clear()
  await clearRateCache()
})

afterEach(() => {
  vi.restoreAllMocks()
  global.fetch = originalFetch
})

describe('fetchFiatQuote', () => {
  it('fetches and caches fiat rates', async () => {
    const firstMock = mockFetchOnce({ rates: { EUR: 0.9 }, date: '2025-01-01' })
    // @ts-expect-error mock fetch
    global.fetch = firstMock
    const quote1 = await fetchFiatQuote('USD', 'EUR')
    expect(quote1.rate).toBeCloseTo(0.9)
    expect(firstMock).toHaveBeenCalledTimes(1)

    // Second call should hit cache and not call fetch again
    const secondMock = vi.fn()
    // @ts-expect-error mock fetch
    global.fetch = secondMock
    const quote2 = await fetchFiatQuote('USD', 'EUR')
    expect(quote2.rate).toBeCloseTo(0.9)
    expect(secondMock).not.toHaveBeenCalled()
  })

  it('force skips the cache: a forced quote always goes to the network', async () => {
    // @ts-expect-error mock fetch
    global.fetch = mockFetchOnce({ rates: { EUR: 0.9 }, date: '2025-01-01' })
    expect((await fetchFiatQuote('USD', 'EUR')).rate).toBe(0.9)

    const forced = mockFetchOnce({ rates: { EUR: 0.8 }, date: '2025-01-02' })
    // @ts-expect-error mock fetch
    global.fetch = forced
    expect((await fetchFiatQuote('USD', 'EUR', undefined, { force: true })).rate).toBe(0.8)
    expect(forced).toHaveBeenCalledTimes(1)

    // The forced result replaced the cached one.
    const idle = vi.fn()
    // @ts-expect-error mock fetch
    global.fetch = idle
    expect((await fetchFiatQuote('USD', 'EUR')).rate).toBe(0.8)
    expect(idle).not.toHaveBeenCalled()

    const crypto = mockFetchOnce({ bitcoin: { usd: 42_000 } })
    // @ts-expect-error mock fetch
    global.fetch = crypto
    await fetchCryptoQuote('BTC', 'USD')
    await fetchCryptoQuote('BTC', 'USD', undefined, { force: true })
    expect(crypto).toHaveBeenCalledTimes(2)
  })
})

describe('fetchCryptoQuote', () => {
  it('fetches crypto spot rates', async () => {
    const fetchSpy = mockFetchOnce({ bitcoin: { usd: 42_000 } })
    // @ts-expect-error mock fetch
    global.fetch = fetchSpy
    const quote = await fetchCryptoQuote('BTC', 'USD')
    expect(quote.rate).toBe(42_000)
    expect(fetchSpy).toHaveBeenCalledTimes(1)
  })
})

describe('convertAmount', () => {
  it('converts using fetched rate', async () => {
    const fetchSpy = mockFetchOnce({ rates: { EUR: 0.5 }, date: '2025-01-01' })
    // @ts-expect-error mock fetch
    global.fetch = fetchSpy
    const converted = await convertAmount(10, 'USD', 'EUR', { kind: 'fiat' })
    expect(converted).toBeCloseTo(5)
  })
})

describe('offline rates snapshot (engine)', () => {
  const originalRates = { ...currencyRates }

  afterEach(() => {
    Object.assign(currencyRates, originalRates)
  })

  // Route frankfurter → EUR quote, coingecko → BTC quote; every other
  // symbol's request resolves without its key, so it fails silently.
  function mockRateApis(fiatRate: number, btcUsd: number) {
    return vi.fn((url: RequestInfo | URL) => {
      const href = String(url)
      if (href.includes('frankfurter')) {
        return Promise.resolve({ ok: true, json: async () => ({ rates: { EUR: fiatRate }, date: '2026-09-06' }) })
      }
      if (href.includes('coingecko')) {
        return Promise.resolve({ ok: true, json: async () => ({ bitcoin: { usd: btcUsd } }) })
      }
      return Promise.reject(new Error(`unexpected url ${href}`))
    })
  }

  it('refreshRates writes a db snapshot and clears the stale flag', async () => {
    await db.rates.put({ key: 'snapshot:engine', payload: { BTC: 12345, USD: 1 }, updatedAt: 1 })
    await initRates()
    expect(currencyRates.BTC).toBe(12345)
    expect(getRatesMeta().stale).toBe(true)

    // @ts-expect-error mock fetch
    global.fetch = mockRateApis(0.9, 42000)
    await refreshRates()

    expect(currencyRates.EUR).toBeCloseTo(0.9)
    expect(currencyRates.BTC).toBe(42000)
    expect(getRatesMeta().stale).toBe(false)
    expect(getRatesMeta().updatedAt).not.toBeNull()

    const snapshot = await db.rates.get('snapshot:engine')
    expect(snapshot).toBeDefined()
    expect((snapshot?.payload as Record<string, number>).BTC).toBe(42000)
    expect((snapshot?.payload as Record<string, number>).EUR).toBeCloseTo(0.9)
  })

  it('initRates loads a snapshot regardless of TTL and marks it stale', async () => {
    // 90 days old — far beyond the 6h quote-cache TTL
    const staleUpdatedAt = Date.now() - 90 * 24 * 3600 * 1000
    await db.rates.put({ key: 'snapshot:engine', payload: { BTC: 12345, USD: 1 }, updatedAt: staleUpdatedAt })
    currencyRates.BTC = 90000

    await initRates()

    expect(currencyRates.BTC).toBe(12345)
    expect(currencyRates.USD).toBe(1)
    expect(getRatesMeta().stale).toBe(true)
    expect(getRatesMeta().updatedAt).toBe(staleUpdatedAt)
  })

  it('total refresh failure stays silent and writes no snapshot', async () => {
    // @ts-expect-error mock fetch — every request rejects
    global.fetch = vi.fn(() => Promise.reject(new Error('network down')))
    await expect(refreshRates()).resolves.toBeUndefined()

    const snapshot = await db.rates.get('snapshot:engine')
    expect(snapshot).toBeUndefined()
  })

  it('initRates without a snapshot is a silent no-op', async () => {
    // ratesMeta is module-global and earlier tests in this file touch it, so
    // assert the no-op as "meta unchanged" rather than absolute values.
    const before = { ...getRatesMeta() }
    await expect(initRates()).resolves.toBeUndefined()
    expect({ ...getRatesMeta() }).toEqual(before)
  })
})

describe('crypto quotes are batched', () => {
  it('N coins produce exactly one simple/price request', async () => {
    const fetchMock = vi.fn().mockResolvedValue({
      ok: true,
      json: async () => ({ bitcoin: { usd: 50000 }, ethereum: { usd: 2500 }, solana: { usd: 100 } }),
    })
    // @ts-expect-error mock fetch
    global.fetch = fetchMock
    const quotes = await fetchCryptoQuotes(['BTC', 'ETH', 'SOL'], 'USD')

    expect(fetchMock).toHaveBeenCalledTimes(1)
    expect(String(fetchMock.mock.calls[0][0])).toBe(
      'https://api.coingecko.com/api/v3/simple/price?ids=bitcoin,ethereum,solana&vs_currencies=usd',
    )
    expect(quotes.BTC.rate).toBe(50000)
    expect(quotes.ETH.rate).toBe(2500)
    expect(quotes.SOL.rate).toBe(100)
  })

  it('refreshRates asks CoinGecko once for all five coins', async () => {
    const fetchMock = vi.fn((url: RequestInfo | URL) => {
      const href = String(url)
      if (href.includes('frankfurter')) {
        return Promise.resolve({ ok: true, json: async () => ({ rates: { EUR: 0.9 }, date: '2026-09-06' }) })
      }
      return Promise.resolve({
        ok: true,
        json: async () => ({
          bitcoin: { usd: 1 }, ethereum: { usd: 2 }, solana: { usd: 3 }, ripple: { usd: 4 }, dogecoin: { usd: 5 },
        }),
      })
    })
    // @ts-expect-error mock fetch
    global.fetch = fetchMock
    const saved = { ...currencyRates }
    await refreshRates({ force: true })
    const gecko = fetchMock.mock.calls.filter(([url]) => String(url).includes('coingecko'))
    expect(gecko).toHaveLength(1)
    expect(String(gecko[0][0])).toContain('ids=bitcoin,ethereum,solana,ripple,dogecoin')
    expect([currencyRates.BTC, currencyRates.ETH, currencyRates.SOL, currencyRates.XRP, currencyRates.DOGE]).toEqual([1, 2, 3, 4, 5])
    Object.assign(currencyRates, saved)
  })

  it('cached coins are not asked for again', async () => {
    // @ts-expect-error mock fetch
    global.fetch = vi.fn().mockResolvedValue({ ok: true, json: async () => ({ bitcoin: { usd: 7 } }) })
    await fetchCryptoQuotes(['BTC'], 'USD')
    const second = vi.fn().mockResolvedValue({ ok: true, json: async () => ({ ethereum: { usd: 8 } }) })
    // @ts-expect-error mock fetch
    global.fetch = second
    const quotes = await fetchCryptoQuotes(['BTC', 'ETH'], 'USD')
    expect(String(second.mock.calls[0][0])).toContain('ids=ethereum&')
    expect(quotes.BTC.rate).toBe(7)
    expect(quotes.ETH.rate).toBe(8)
  })
})
