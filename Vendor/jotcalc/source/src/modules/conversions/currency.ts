import Decimal from 'decimal.js'
import type { RateCacheRecord } from '../../services/db'
import { db } from '../../services/db'

export type CurrencyQuote = {
  base: string
  quote: string
  rate: number
  asOf: string
  source: string
}

const DEFAULT_TTL_MS = 1000 * 60 * 60 * 6 // 6 hours

const cryptoIdMap: Record<string, string> = {
  btc: 'bitcoin',
  eth: 'ethereum',
  sol: 'solana',
  xrp: 'ripple',
  doge: 'dogecoin',
  usdt: 'tether',
}

function cacheKey(kind: 'fiat' | 'crypto', base: string, quote: string, date?: string) {
  return `${kind}:${base.toUpperCase()}:${quote.toUpperCase()}:${date ?? 'latest'}`
}

const memoryCache = new Map<string, { value: CurrencyQuote; updatedAt: number }>()

async function getCached(key: string, ttl = DEFAULT_TTL_MS): Promise<CurrencyQuote | null> {
  const memoryHit = memoryCache.get(key)
  if (memoryHit && Date.now() - memoryHit.updatedAt <= ttl) {
    return memoryHit.value
  }
  try {
    const hit = await db.rates?.get(key as RateCacheRecord['key'])
    if (!hit) return null
    if (Date.now() - hit.updatedAt > ttl) return null
    return hit.payload as CurrencyQuote
  } catch (error) {
    console.warn('Cache read failed', error)
    return null
  }
}

async function setCache(key: string, value: CurrencyQuote): Promise<void> {
  memoryCache.set(key, { value, updatedAt: Date.now() })
  try {
    await db.rates?.put({ key, payload: value, updatedAt: Date.now() })
  } catch (error) {
    console.warn('Cache write failed', error)
  }
}

async function fetchFiatFromApi(base: string, quote: string, date?: string): Promise<CurrencyQuote> {
  // Using api.frankfurter.dev - free, no API key required, based on ECB data.
  // (frankfurter.app now 301s here without CORS headers on the redirect, which
  // breaks browser fetches — call the canonical host directly.)
  const endpoint = date
    ? `https://api.frankfurter.dev/v1/${date}?from=${encodeURIComponent(base)}&to=${encodeURIComponent(quote)}`
    : `https://api.frankfurter.dev/v1/latest?from=${encodeURIComponent(base)}&to=${encodeURIComponent(quote)}`
  const res = await fetch(endpoint)
  if (!res.ok) throw new Error(`FX request failed: ${res.status}`)
  const data = await res.json() as { rates: Record<string, number>; date: string }
  const rate = data.rates?.[quote.toUpperCase()]
  if (typeof rate !== 'number') throw new Error('FX rate missing')
  return {
    base: base.toUpperCase(),
    quote: quote.toUpperCase(),
    rate,
    asOf: data.date,
    source: 'frankfurter.dev',
  }
}

function formatDateForHistory(date: string): string {
  const parsed = new Date(date)
  if (Number.isNaN(parsed.getTime())) throw new Error('Invalid crypto history date')
  return [String(parsed.getUTCDate()).padStart(2, '0'), String(parsed.getUTCMonth() + 1).padStart(2, '0'), parsed.getUTCFullYear()].join('-')
}

async function fetchCryptoFromApi(symbol: string, quote: string, date?: string): Promise<CurrencyQuote> {
  const id = cryptoIdMap[symbol.toLowerCase()] ?? symbol.toLowerCase()
  if (date) {
    const dmy = formatDateForHistory(date)
    const endpoint = `https://api.coingecko.com/api/v3/coins/${id}/history?date=${dmy}`
    const res = await fetch(endpoint)
    if (!res.ok) throw new Error(`Crypto history failed: ${res.status}`)
    const data = await res.json() as { market_data?: { current_price?: Record<string, number> } }
    const rate = data.market_data?.current_price?.[quote.toLowerCase()]
    if (typeof rate !== 'number') throw new Error('Crypto rate missing')
    return {
      base: symbol.toUpperCase(),
      quote: quote.toUpperCase(),
      rate,
      asOf: date,
      source: 'coingecko',
    }
  }
  const endpoint = `https://api.coingecko.com/api/v3/simple/price?ids=${id}&vs_currencies=${quote.toLowerCase()}`
  const res = await fetch(endpoint)
  if (!res.ok) throw new Error(`Crypto request failed: ${res.status}`)
  const data = await res.json() as Record<string, Record<string, number>>
  const rate = data[id]?.[quote.toLowerCase()]
  if (typeof rate !== 'number') throw new Error('Crypto rate missing')
  return {
    base: symbol.toUpperCase(),
    quote: quote.toUpperCase(),
    rate,
    asOf: new Date().toISOString(),
    source: 'coingecko',
  }
}

/** `force` skips the 6-hour quote cache (a manual "Refresh now" must hit the network). */
export type QuoteOptions = { force?: boolean }

export async function fetchFiatQuote(base: string, quote: string, date?: string, opts: QuoteOptions = {}): Promise<CurrencyQuote> {
  const key = cacheKey('fiat', base, quote, date)
  const cached = opts.force ? null : await getCached(key)
  if (cached) return cached
  const fresh = await fetchFiatFromApi(base, quote, date)
  await setCache(key, fresh)
  return fresh
}

export async function fetchCryptoQuote(symbol: string, quote: string, date?: string, opts: QuoteOptions = {}): Promise<CurrencyQuote> {
  const key = cacheKey('crypto', symbol, quote, date)
  const cached = opts.force ? null : await getCached(key)
  if (cached) return cached
  const fresh = await fetchCryptoFromApi(symbol, quote, date)
  await setCache(key, fresh)
  return fresh
}

/**
 * Latest prices for several coins in one CoinGecko `simple/price` request
 * (their terms ask for few calls). Each coin is cached like a single quote;
 * only coins missing from the cache (or all of them with `force`) are asked
 * for. A coin the response leaves out is missing from the result.
 */
export async function fetchCryptoQuotes(
  symbols: string[],
  quote: string,
  opts: QuoteOptions = {},
): Promise<Record<string, CurrencyQuote>> {
  const result: Record<string, CurrencyQuote> = {}
  const missing: string[] = []
  for (const symbol of symbols) {
    const cached = opts.force ? null : await getCached(cacheKey('crypto', symbol, quote))
    if (cached) result[symbol] = cached
    else missing.push(symbol)
  }
  if (missing.length === 0) return result
  const ids = missing.map((symbol) => cryptoIdMap[symbol.toLowerCase()] ?? symbol.toLowerCase())
  const vs = quote.toLowerCase()
  const res = await fetch(`https://api.coingecko.com/api/v3/simple/price?ids=${ids.map(encodeURIComponent).join(',')}&vs_currencies=${vs}`)
  if (!res.ok) throw new Error(`Crypto request failed: ${res.status}`)
  const data = await res.json() as Record<string, Record<string, number>>
  const asOf = new Date().toISOString()
  for (const [index, symbol] of missing.entries()) {
    const rate = data[ids[index]]?.[vs]
    if (typeof rate !== 'number') continue
    const fresh: CurrencyQuote = { base: symbol.toUpperCase(), quote: quote.toUpperCase(), rate, asOf, source: 'coingecko' }
    await setCache(cacheKey('crypto', symbol, quote), fresh)
    result[symbol] = fresh
  }
  return result
}

export async function convertAmount(amount: number, base: string, quote: string, opts?: { date?: string; kind?: 'fiat' | 'crypto' }) {
  const kind = opts?.kind ?? 'fiat'
  const quoteData = kind === 'fiat'
    ? await fetchFiatQuote(base, quote, opts?.date)
    : await fetchCryptoQuote(base, quote, opts?.date)
  return new Decimal(amount).mul(quoteData.rate).toNumber()
}

export async function clearRateCache() {
  memoryCache.clear()
  try {
    await db.rates?.clear()
  } catch (error) {
    console.warn('Cache clear failed', error)
  }
}
