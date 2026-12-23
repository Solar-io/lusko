import { fetchCryptoQuotes, fetchFiatQuote } from '../conversions/currency'
import { db } from '../../services/db'

const RATES_SNAPSHOT_KEY = 'snapshot:engine'

export type RatesMeta = {
  /** When the currently-loaded rates were fetched (null = hard-coded defaults only) */
  updatedAt: number | null
  /** True while rates came from the offline snapshot and no refresh has succeeded since */
  stale: boolean
}

const ratesMeta: RatesMeta = { updatedAt: null, stale: false }

export function getRatesMeta(): Readonly<RatesMeta> {
  return ratesMeta
}

/** Persist the current in-memory map as the offline snapshot (best-effort) */
async function persistSnapshot(): Promise<void> {
  try {
    await db.rates.put({
      key: RATES_SNAPSHOT_KEY,
      payload: { ...currencyRates },
      updatedAt: Date.now(),
    })
  } catch {
    // Snapshot persistence is best-effort; the app stays usable without it.
  }
}

// Cached rates for use in synchronous calculations
// Initialize with reasonable defaults so variables work immediately on page load
// These will be updated with live data when refreshRates() completes
export const currencyRates: Record<string, number> = {
  // Base currency
  USD: 1,
  // Fiat currencies (approximate rates vs USD)
  EUR: 0.92,
  GBP: 0.79,
  JPY: 157,
  CAD: 1.44,
  AUD: 1.60,
  // Cryptocurrencies (approximate USD values - will be updated with live data)
  BTC: 90000,
  ETH: 3400,
  SOL: 190,
  XRP: 2.1,
  DOGE: 0.32,
  // Commodities (approximate USD per troy oz)
  GOLD: 2650,
  SILVER: 30,
}

// Supported currency/crypto symbols
export const CURRENCY_SYMBOLS = [
  // Cryptocurrencies
  'BTC',
  'ETH',
  'SOL',
  'XRP',
  'DOGE',
  // Fiat currencies (USD is base = 1)
  'USD',
  'EUR',
  'GBP',
  'JPY',
  'CAD',
  'AUD',
  // Commodities (would need separate API, using placeholders)
  'GOLD',
  'SILVER',
]

// Crypto symbols that need to be fetched from CoinGecko
export const CRYPTO_SYMBOLS = ['BTC', 'ETH', 'SOL', 'XRP', 'DOGE']

// Fiat symbols that need to be fetched from exchangerate.host
const FIAT_SYMBOLS = ['EUR', 'GBP', 'JPY', 'CAD', 'AUD']

/**
 * Refresh currency and crypto rates from external APIs
 * This should be called on app load and periodically (e.g., hourly)
 *
 * `force` bypasses the 6-hour per-quote cache. Without it a refresh inside
 * that window re-reads cached quotes and changes nothing.
 */
export async function refreshRates(opts: { force?: boolean } = {}): Promise<void> {
  let succeeded = 0
  try {
    // USD is the base currency
    currencyRates.USD = 1

    // Fetch crypto rates in USD: one request for all coins
    const cryptoPromise = (async () => {
      try {
        const quotes = await fetchCryptoQuotes(CRYPTO_SYMBOLS, 'USD', opts)
        for (const [symbol, quote] of Object.entries(quotes)) {
          currencyRates[symbol] = quote.rate
          succeeded += 1
        }
        for (const symbol of CRYPTO_SYMBOLS) {
          // Keep the previous value for a coin the response left out
          if (!(symbol in quotes)) console.warn(`Failed to fetch ${symbol} rate`)
        }
      } catch (error) {
        console.warn('Failed to fetch crypto rates:', error)
        // Keep previous values if the fetch fails
      }
    })()

    // Fetch fiat rates (base EUR, convert to USD base)
    const fiatPromises = FIAT_SYMBOLS.map(async (symbol) => {
      try {
        const quote = await fetchFiatQuote('USD', symbol, undefined, opts)
        currencyRates[symbol] = quote.rate
        succeeded += 1
      } catch (error) {
        console.warn(`Failed to fetch ${symbol} rate:`, error)
        // Keep previous value if fetch fails
      }
    })

    // Commodity placeholders (would need separate API like Metals-API)
    // Using approximate values for now
    currencyRates.GOLD = 2650 // USD per troy oz (approximate)
    currencyRates.SILVER = 30 // USD per troy oz (approximate)

    await Promise.all([cryptoPromise, ...fiatPromises])

    if (succeeded > 0) {
      ratesMeta.updatedAt = Date.now()
      ratesMeta.stale = false
      await persistSnapshot()
    }

    console.log('Currency rates refreshed:', currencyRates)
  } catch (error) {
    console.error('Failed to refresh currency rates:', error)
  }
}

/**
 * Boot-time loader (wired by the UI shell): hydrate the in-memory map from the
 * persisted snapshot REGARDLESS of TTL so the engine starts with last-known
 * rates even when the network is hard down. Values loaded this way are marked
 * stale; a successful refreshRates() clears the flag. The hard-coded fallbacks
 * above remain the floor beneath everything.
 */
export async function initRates(): Promise<void> {
  try {
    const snapshot = await db.rates.get(RATES_SNAPSHOT_KEY)
    if (!snapshot) return
    const payload = snapshot.payload as Record<string, unknown> | null
    if (payload === null || typeof payload !== 'object') return
    for (const [key, value] of Object.entries(payload)) {
      if (typeof value === 'number' && Number.isFinite(value)) {
        currencyRates[key] = value
      }
    }
    ratesMeta.updatedAt = snapshot.updatedAt
    ratesMeta.stale = true
  } catch {
    // Offline cache load is best-effort; defaults remain in place.
  }
}

/** USD and the fetched fiat currencies: amounts show two decimals */
export function isFiat(symbol: string): boolean {
  const upper = symbol.toUpperCase()
  return upper === 'USD' || FIAT_SYMBOLS.includes(upper)
}

/**
 * USD value of one unit of `symbol`, or undefined without a usable rate.
 * `currencyRates` stores fiat as units per USD (frankfurter's `EUR 0.92`) and
 * crypto and commodities as USD per unit (`BTC 90000`), so fiat is inverted
 * here. The stored map and its snapshot keep their shape.
 */
export function usdPerUnit(symbol: string): number | undefined {
  const upper = symbol.toUpperCase()
  const rate = currencyRates[upper]
  if (typeof rate !== 'number' || !Number.isFinite(rate) || rate <= 0) return undefined
  return FIAT_SYMBOLS.includes(upper) ? 1 / rate : rate
}

/**
 * Get all current rates as a context object for the parser, each as the USD
 * value of one unit (so `138 * EUR` is 138 EUR in USD).
 * Returns both uppercase and lowercase versions for case-insensitive matching
 */
export function getRatesContext(): Record<string, number> {
  const context: Record<string, number> = {}
  for (const key of Object.keys(currencyRates)) {
    const usd = usdPerUnit(key)
    if (usd === undefined) continue
    context[key] = usd // Uppercase: BTC, USD, EUR
    context[key.toLowerCase()] = usd // Lowercase: btc, usd, eur
  }
  return context
}
