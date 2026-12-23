import { expect, test as base } from '@playwright/test'
import type { Browser, BrowserContext } from '@playwright/test'

/**
 * Every e2e test runs against fixed exchange rates and never reaches a rate
 * API. The app refreshes rates on load (`refreshRates`: frankfurter.dev for
 * fiat, coingecko for crypto), so without this a row like `1 JPY to USD`
 * shows whatever the live rate is that day (0.0064 one day, 0.0063 the next).
 *
 * The fixed rates are the app's own hard-coded defaults (currencyRates.ts),
 * so a test sees the same numbers whether the refresh ran or not. Expected
 * values in currency tests are hardcoded from these: 1 JPY is 1 / 157 USD,
 * shown 0.0064; 1 BTC is 90,000 USD.
 *
 * A test that checks the "rates updated" UI may route the same hosts itself:
 * Playwright runs the most recently registered matching route first, so its
 * own stub wins over this one.
 */

/** Units per USD, as frankfurter answers `from=USD&to=XXX` */
export const FIXED_FIAT_PER_USD: Record<string, number> = {
  EUR: 0.92,
  GBP: 0.79,
  JPY: 157,
  CAD: 1.44,
  AUD: 1.6,
}

/** USD per coin, by coingecko id */
export const FIXED_CRYPTO_USD: Record<string, number> = {
  bitcoin: 90000,
  ethereum: 3400,
  solana: 190,
  ripple: 2.1,
  dogecoin: 0.32,
  tether: 1,
}

const CORS = { 'access-control-allow-origin': '*' }

/** localStorage key of the first-run "About using JotCalc" notice (src/lib/disclaimer.ts) */
export const DISCLAIMER_SEEN_KEY = 'jotcalc-disclaimer-v1'

/** Script that makes the browser a returning visitor: the first-run notice was already dismissed. */
function markDisclaimerSeen(key: string) {
  try {
    if (localStorage.getItem(key) === null) localStorage.setItem(key, '1')
  } catch {
    // storage blocked: nothing to pre-set
  }
}

/** A new browser context, as `browser.newContext()`, for a returning visitor (no first-run notice). */
export async function newReturningContext(browser: Browser): Promise<BrowserContext> {
  const context = await browser.newContext()
  await context.addInitScript(markDisclaimerSeen, DISCLAIMER_SEEN_KEY)
  return context
}

export const test = base.extend<{ fixedRates: void; disclaimerSeen: boolean }>({
  // Every test starts as a returning visitor who has dismissed the first-run notice, so it does
  // not sit over the page. The first-run spec sets `disclaimerSeen: false` to see it.
  disclaimerSeen: [true, { option: true }],
  page: async ({ page, disclaimerSeen }, provide) => {
    if (disclaimerSeen) {
      await page.addInitScript(markDisclaimerSeen, DISCLAIMER_SEEN_KEY)
    }
    await provide(page)
  },
  fixedRates: [
    async ({ page }, use) => {
      await page.route('https://api.frankfurter.dev/**', (route) => {
        const url = new URL(route.request().url())
        const to = (url.searchParams.get('to') ?? '').toUpperCase()
        const rate = FIXED_FIAT_PER_USD[to]
        if (rate === undefined) return route.fulfill({ status: 404, json: {}, headers: CORS })
        return route.fulfill({ json: { rates: { [to]: rate }, date: '2026-09-30' }, headers: CORS })
      })
      await page.route('https://api.coingecko.com/**', (route) => {
        const url = new URL(route.request().url())
        const history = url.pathname.match(/\/coins\/([^/]+)\/history/)
        if (history) {
          const usd = FIXED_CRYPTO_USD[history[1]]
          if (usd === undefined) return route.fulfill({ status: 404, json: {}, headers: CORS })
          return route.fulfill({ json: { market_data: { current_price: { usd } } }, headers: CORS })
        }
        // One request prices every coin: `ids=bitcoin,ethereum,...`
        const ids = (url.searchParams.get('ids') ?? '').split(',').filter((id) => FIXED_CRYPTO_USD[id] !== undefined)
        if (ids.length === 0) return route.fulfill({ status: 404, json: {}, headers: CORS })
        return route.fulfill({ json: Object.fromEntries(ids.map((id) => [id, { usd: FIXED_CRYPTO_USD[id] }])), headers: CORS })
      })
      await use()
    },
    { auto: true },
  ],
})

export { expect }

/** A file as Export > JSON writes it: one sheet record. */
export function sheetFile(name: string, content: string): Buffer {
  return Buffer.from(JSON.stringify({ id: `file-${name}`, name, content, updatedAt: 1000 }, null, 2))
}
