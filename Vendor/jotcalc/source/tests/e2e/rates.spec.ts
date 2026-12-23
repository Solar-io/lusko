import { expect, test } from './fixtures'

/**
 * Engine-adjacent change E2 (build plan 1.10). The calc worker was a second
 * module instance that never loaded rates, so its result (posted ~100ms after
 * each edit) replaced the main-thread result with one computed from the
 * hard-coded default rates (BTC 90000). This pins the fix: a value computed
 * from refreshed rates stays on screen.
 *
 * Both rate hosts are routed to fixtures, so the test never touches the network.
 */

const CORS = { 'access-control-allow-origin': '*' }

/**
 * Where to click to put the caret in an empty sheet: on line 1. The middle of
 * the editor is not free on an empty sheet: the example list (N2) sits there,
 * above the textarea, and a click on it inserts an example.
 */
const LINE_ONE = { position: { x: 100, y: 14 } }

test.describe('Rates', () => {
  test('a refreshed rate is not overwritten by the default rates', async ({ page }) => {
    await page.route('https://api.coingecko.com/**', (route) => {
      const ids = (new URL(route.request().url()).searchParams.get('ids') ?? '').split(',')
      return route.fulfill({ json: Object.fromEntries(ids.map((id) => [id, { usd: 42000 }])), headers: CORS })
    })
    await page.route('https://api.frankfurter.dev/**', (route) => {
      const to = new URL(route.request().url()).searchParams.get('to') ?? ''
      return route.fulfill({ json: { rates: { [to]: 0.5 }, date: '2026-09-30' }, headers: CORS })
    })

    const bitcoin = page.waitForResponse((res) => res.url().includes('ids=bitcoin'))
    await page.goto('/')
    await bitcoin
    // Let the refresh promise chain write the fetched rate into the engine map.
    await page.waitForTimeout(300)

    await page.locator('.ledger-input').click(LINE_ONE)
    // ADR-20260930-001: `1 BTC` stays in BTC; the rate is only used when converting.
    await page.keyboard.type('1 BTC in USD')

    const value = page.locator('.value-cell .ink').first()
    await expect(value).toHaveText('42,000.00')
    // The worker used to answer ~100ms after the last edit; wait well past it.
    await page.waitForTimeout(800)
    await expect(value).toHaveText('42,000.00')
  })
})
