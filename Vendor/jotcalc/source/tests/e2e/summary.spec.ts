import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * Summary panel and status bar e2e (phase 5: S1-S4, B1-B4), against the build
 * the built app.
 *
 * Each test starts from empty storage: the app boots with one empty sheet.
 * The Kitchen remodel sheet is the Main artboard's, with the two date lines
 * written in the syntax the engine reads (tests/unit/fixtures/sheets.ts says
 * why; dates are neither values nor skipped lines, so no figure moves). Every
 * expected figure is copied from the artboard, not computed.
 */

const KITCHEN = [
  '# Kitchen remodel', // 1
  'start = 10/12/2026', // 2
  'addDays(start, 42)', // 3
  '', // 4
  '## Materials', // 5
  'cabinets = 14 × $385', // 6
  'countertop = 42 × $68', // 7
  'tile = $1.2k', // 8
  'hardware = 28 × $9.50', // 9
  '', // 10
  '## Labor', // 11
  'demo = 2 × 8 × $65', // 12
  'install = 5 × 8 × $85', // 13
  'electrician = 6 × $110', // 14
  '', // 15
  '## Fees', // 16
  'permit = $340', // 17
  'disposal = dumpster × 2', // 18
  '// get two more quotes before booking', // 19
]

/** A click on line 1: on an empty sheet the example list covers the middle of the editor. */
const LINE_ONE = { position: { x: 100, y: 14 } }
const DOC_START = process.platform === 'darwin' ? 'Meta+ArrowUp' : 'Control+Home'

/** Put a whole sheet into the empty editor in one input event, as a paste does. */
async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

const panel = (page: Page) => page.getByRole('complementary', { name: 'Sheet summary' })
const toggle = (page: Page) => page.locator('header.sheet-header').getByRole('button', { name: 'Summary panel' })
const statusBar = (page: Page) => page.locator('footer.status-bar')

/** Where the textarea's caret is, and which rendered row is current. */
async function caretLine(page: Page) {
  return page.locator('.ledger-input').evaluate((el) => {
    const area = el as HTMLTextAreaElement
    const before = area.value.slice(0, area.selectionStart)
    return { line: before.split('\n').length, col: before.length - before.lastIndexOf('\n') - 1 }
  })
}

test.describe('Summary panel', () => {
  test('total, caption and three section rows match the sheet', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await expect(panel(page)).toBeVisible()

    // S1: one unit, so one total with its unit, and the caption.
    const totals = panel(page).locator('.summary-total')
    await expect(totals).toHaveCount(1)
    await expect(totals.locator('.summary-total-number')).toHaveText('15,152.00')
    await expect(totals.locator('.summary-total-unit')).toHaveText('USD')
    await expect(panel(page).locator('.summary-caption')).toHaveText('8 values in 3 sections. 1 line skipped.')

    // S2: name, share, subtotal and a bar as wide as the share.
    const sections = panel(page).locator('.summary-section')
    await expect(sections).toHaveCount(3)
    await expect(sections.locator('.summary-section-name')).toHaveText(['Materials', 'Labor', 'Fees'])
    await expect(sections.locator('.summary-section-share')).toHaveText(['64%', '34%', '2%'])
    await expect(sections.locator('.summary-section-total')).toHaveText(['9,712.00', '5,100.00', '340.00'])
    const bars = sections.locator('.summary-bar-fill')
    await expect(bars).toHaveCount(3)
    const widths = await bars.evaluateAll((els) =>
      els.map((el) => Math.round((el.getBoundingClientRect().width / el.parentElement!.getBoundingClientRect().width) * 100)),
    )
    expect(widths).toEqual([64, 34, 2])

    // S3: the one line that could not be worked out, with where and what next.
    // The dot is decoration: the heading reads "Issues 1".
    await expect(panel(page).getByRole('heading', { name: /^Issues\s+1$/ })).toBeVisible()
    await expect(panel(page).getByRole('heading', { name: /^Issues/ })).toHaveText('Issues · 1')
    const issues = panel(page).locator('.summary-issue')
    await expect(issues).toHaveCount(1)
    await expect(issues.locator('.summary-issue-reason')).toHaveText('dumpster is not defined')
    await expect(issues.locator('.summary-issue-detail')).toHaveText(
      'Line 18. Give it a value on an earlier line, or replace it with a number.',
    )

    // The panel sits beside the ledger at 300px, not over it (1280px window).
    const box = await panel(page).boundingBox()
    const ledger = await page.locator('.ledger').boundingBox()
    expect(box?.width).toBe(300)
    expect(Math.abs((ledger?.x ?? 0) + (ledger?.width ?? 0) - (box?.x ?? 0))).toBeLessThanOrEqual(0.5)

    // The total adds up the numbers the rows show, in their unit. In dollars
    // the engine's own running total happens to agree; in inches it does not
    // (it adds metres: 1.524), so this sheet tells the two apart.
    await page.getByRole('button', { name: /^New sheet/ }).click()
    await expect(page.locator('.ledger-input')).toHaveValue('')
    await fillSheet(page, ['## Shelf', '48 in', '12 in'])
    await expect(totals.locator('.summary-total-number')).toHaveText('60')
    await expect(totals.locator('.summary-total-unit')).toHaveText('in')
    await expect(sections.locator('.summary-section-total')).toHaveText(['60'])
    await expect(sections.locator('.summary-section-share')).toHaveText(['100%'])
    await expect(panel(page).locator('.summary-caption')).toHaveText('2 values in 1 section.')
  })

  test('a sheet in mixed units lists a total per unit, says why, and shares follow the primary unit', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, ['## Shelf', '48 in', '12 in', '$20', '## Trim', '30 in'])

    // Largest count first, never converted.
    const totals = panel(page).locator('.summary-total')
    await expect(totals).toHaveCount(2)
    await expect(totals.nth(0)).toHaveText('90in')
    await expect(totals.nth(1)).toHaveText('20.00USD')
    await expect(panel(page).locator('.summary-caption')).toHaveText(
      '4 values in 2 sections. Units differ, so they are totalled separately.',
    )

    // Shares are taken in the primary unit (in): Trim is 30 of 90 in. Shelf
    // mixes units itself, so it says so and shows no share (QA fix 2026-09-30;
    // this used to hide every share because the sheet mixed units).
    const sections = panel(page).locator('.summary-section')
    await expect(sections).toHaveCount(2)
    await expect(sections.nth(0)).toHaveText('Shelfmixed')
    await expect(sections.nth(1)).toHaveText('Trim33%30 in')
    await expect(panel(page).locator('.summary-section-share')).toHaveText(['33%'])
    await expect(panel(page).locator('.summary-bar')).toHaveCount(1)

    // The status bar sums a mixed selection per unit and gives no average.
    await page.keyboard.press(DOC_START)
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Shift+ArrowDown')
    await expect(statusBar(page).locator('.status-item').first()).toHaveText('4 lines selected')
    await expect(statusBar(page)).toContainText('Sum 60 in · 20.00 USD')
    await expect(statusBar(page)).not.toContainText('Average')
  })

  test('clicking a section or an issue moves the caret to that line', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    const rows = page.locator('.ledger-row')
    expect(await caretLine(page)).toEqual({ line: 19, col: 37 })

    await panel(page).locator('.summary-section', { hasText: 'Labor' }).click()
    await expect(page.locator('.ledger-input')).toBeFocused()
    expect(await caretLine(page)).toEqual({ line: 11, col: 0 })
    await expect(rows.nth(10)).toHaveClass(/current/)
    await expect(rows.nth(10).locator('.ledger-caret')).toHaveCount(1)
    await expect(statusBar(page).locator('.status-item').first()).toHaveText('Ln 11, Col 1')

    await panel(page).locator('.summary-issue').click()
    await expect(page.locator('.ledger-input')).toBeFocused()
    expect(await caretLine(page)).toEqual({ line: 18, col: 0 })
    await expect(rows.nth(17)).toHaveClass(/current/)
    await expect(rows.nth(17).locator('.ledger-caret')).toHaveCount(1)
    // The caret is on it now, so it is the line being typed: no longer listed as an issue.
    await expect(panel(page).locator('.summary-issue')).toHaveCount(0)
  })

  test('⌘. and the header button toggle the panel; state survives reload; hidden on an empty sheet', async ({
    page,
  }) => {
    await page.goto('/')
    // Open by default, but an empty sheet has nothing to sum: no panel, and
    // the toggle says so (off, inert, with a reason) instead of claiming it is on.
    await expect(page.locator('.ledger-row')).toHaveCount(1)
    await expect(panel(page)).toHaveCount(0)
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    await expect(toggle(page)).toHaveAttribute('aria-disabled', 'true')
    await expect(toggle(page)).toHaveAttribute('title', 'Nothing to summarise yet')
    // A press there does not flip the hidden preference.
    await toggle(page).click({ force: true })
    await page.keyboard.press('ControlOrMeta+Period')
    expect((await page.evaluate(() => localStorage.getItem('jotcalc-ui-v1'))) ?? '').not.toContain('"summaryOpen":false')
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')

    await fillSheet(page, ['rent = $2150', 'utilities = $180'])
    await expect(panel(page)).toBeVisible()
    await expect(panel(page).locator('.summary-total-number')).toHaveText('2,330.00')
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'true')
    await expect(toggle(page)).toHaveAttribute('aria-disabled', 'false')

    // The header button hides it, and that is remembered.
    await toggle(page).click()
    await expect(panel(page)).toHaveCount(0)
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    // The sheet itself is on disk before the reload.
    await expect(statusBar(page).locator('.status-save')).toHaveText('Saved on this device')
    expect(JSON.parse((await page.evaluate(() => localStorage.getItem('jotcalc-ui-v1'))) ?? '{}')).toEqual({
      state: { sidebarHidden: false, summaryOpen: false },
      version: 0,
    })
    await page.reload()
    await expect(page.locator('.ledger-row')).toHaveCount(2)
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    await expect(panel(page)).toHaveCount(0)

    // ⌘. brings it back, from anywhere, and hides it again.
    await page.keyboard.press('ControlOrMeta+Period')
    await expect(panel(page)).toBeVisible()
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'true')
    await page.locator('.ledger-input').click()
    await page.keyboard.press('ControlOrMeta+Period')
    await expect(panel(page)).toHaveCount(0)
    await page.keyboard.press('ControlOrMeta+Period')
    await expect(panel(page)).toBeVisible()

    // Open, but a new (empty) sheet shows no panel until it has content.
    await page.getByRole('button', { name: /^New sheet/ }).click()
    await expect(page.locator('.ledger-input')).toHaveValue('')
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    await expect(panel(page)).toHaveCount(0)
    await page.locator('.ledger-input').click(LINE_ONE)
    await page.keyboard.type('4')
    await expect(panel(page)).toBeVisible()
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'true')
  })

  test('below 1100px the panel overlays the ledger instead of narrowing it', async ({ page }) => {
    await page.setViewportSize({ width: 1024, height: 720 })
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await expect(panel(page)).toBeVisible()
    const ledger = await page.locator('.ledger').boundingBox()
    const box = await panel(page).boundingBox()
    // The ledger keeps the whole pane (1024 less the 268px sidebar)…
    expect(ledger?.width).toBe(756)
    // …and the panel covers its right edge.
    expect(box?.width).toBe(300)
    expect((box?.x ?? 0) + (box?.width ?? 0)).toBe(1024)
    expect(await panel(page).evaluate((el) => getComputedStyle(el).position)).toBe('absolute')
  })

  test('restatements are left out of the Total, the section row and the heading subtotal', async ({ page }) => {
    await page.goto('/')
    // `stay` and `stay in USD` restate stay and are not added; €1 is
    // independent, so the Total is 301.00 EUR from 2 values
    await fillSheet(page, ['## Stay', 'stay = 3 × €100', 'stay', 'stay in USD', '€1'])
    const totals = panel(page).locator('.summary-total')
    await expect(totals).toHaveCount(1)
    await expect(totals.locator('.summary-total-number')).toHaveText('301.00')
    await expect(totals.locator('.summary-total-unit')).toHaveText('EUR')
    await expect(panel(page).locator('.summary-caption')).toHaveText('2 values in 1 section.')
    await expect(panel(page).locator('.summary-section-total')).toHaveText(['301.00'])
    await expect(page.locator('.ledger-row').nth(0).locator('.value-section')).toHaveText('301.00')
  })

  test('a line another line uses counts through that line: rent + food = total shows 2,100.00 once', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, ['## A', 'rent = $1,500', 'food = $600', '## B', 'total = rent + food'])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('2,100.00')
    await expect(panel(page).locator('.summary-total-unit')).toHaveText('USD')
    await expect(panel(page).locator('.summary-caption')).toHaveText('1 value in 2 sections.')
    await expect(page.locator('.ledger-row').nth(4).locator('.value-number')).toHaveText('2,100.00')
    // A holds only inputs, so it has no subtotal; B holds the total line
    await expect(panel(page).locator('.summary-section-name')).toHaveText(['A', 'B'])
    await expect(panel(page).locator('.summary-section-total')).toHaveText(['2,100.00'])
    await expect(page.locator('.ledger-row').nth(0).locator('.value-section')).toHaveCount(0)
    await expect(page.locator('.ledger-row').nth(3).locator('.value-section')).toHaveText('2,100.00')
  })

  test('a sheet where lines build on earlier lines shows TOTAL 158, subtotals on the headings and bars', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, [
      '#scratch', '', '', '## Test sub', '4 + 5', 'line5 × 5', 'line6 + 44', '',
      '## section 2', '44 + 2', '', '## test sub 3', '4 + 8', '8 + 3',
    ])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('158')
    await expect(panel(page).locator('.summary-caption')).not.toContainText('build on each other')
    const sections = panel(page).locator('.summary-section')
    await expect(sections.locator('.summary-section-name')).toHaveText(['Test sub', 'section 2', 'test sub 3'])
    await expect(sections.locator('.summary-section-total')).toHaveText(['89', '46', '23'])
    await expect(sections.locator('.summary-section-share')).toHaveText(['56%', '29%', '15%'])
    await expect(sections.locator('.summary-bar-fill')).toHaveCount(3)
    // The `## Test sub` heading line (row 4) shows its subtotal
    await expect(page.locator('.ledger-row').nth(3).locator('.value-section')).toHaveText('89')
    await expect(page.locator('.ledger-row').nth(8).locator('.value-section')).toHaveText('46')
    await expect(page.locator('.ledger-row').nth(11).locator('.value-section')).toHaveText('23')
    await page.screenshot({ path: '/tmp/jotcalc-sams-sheet.png' })
  })

  test('the TOTAL and a section subtotal copy when clicked, in the rows’ format', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await panel(page).locator('.summary-total').click()
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('15,152.00 USD')
    await expect(panel(page).locator('.summary-total .copy-figure-done')).toHaveText('Copied')
    await panel(page).locator('.summary-section-total', { hasText: '5,100.00' }).click()
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('5,100.00 USD')
  })

  test('fiat totals add the cents shown: three rows of $10 / 3 total 9.99', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['$10 / 3', '$10 / 3', '$10 / 3'])
    await expect(page.locator('.ledger-row .value-number').first()).toHaveText('3.33')
    await expect(panel(page).locator('.summary-total-number')).toHaveText('9.99')
  })

  test('a half cent rounds the same in the row and the TOTAL: two $1.005 rows show 1.01 and total 2.02 (QA round 2)', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, ['$1.005', '$1.005'])
    await expect(page.locator('.ledger-row .value-number')).toHaveText(['1.01', '1.01'])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('2.02')
  })

  test('converted times total their exact durations: 30 min and 100 min to h total 2 h 10 min (QA round 3)', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, ['30 min', '100 min to h'])
    await expect(page.locator('.ledger-row .value-number').nth(1)).toHaveText('1.67')
    await expect(panel(page).locator('.summary-total-number')).toHaveText('2 h 10 min')
  })

  test('decimal totals have no float noise: 0.1 kg + 0.2 kg - 0.3 kg totals 0 (QA round 2)', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['0.1 kg', '0.2 kg', '-0.3 kg'])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('0')
    await expect(panel(page).locator('.summary-total-unit')).toHaveText('kg')
  })

  test('unitless helpers stay out of a sheet with units: 840.00 EUR alone, 1 value', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['nights = 6', 'hotel = 6 × €140', 'hotel in USD', '## Inputs', 'travelers = 2'])
    const totals = panel(page).locator('.summary-total')
    await expect(totals).toHaveCount(1)
    await expect(totals.locator('.summary-total-number')).toHaveText('840.00')
    await expect(totals.locator('.summary-total-unit')).toHaveText('EUR')
    await expect(panel(page).locator('.summary-caption')).toHaveText('1 value in 1 section.')
    // The Inputs section holds only a unitless number: no subtotal anywhere.
    await expect(panel(page).locator('.summary-section-name')).toHaveText(['Inputs'])
    await expect(panel(page).locator('.summary-section-total')).toHaveCount(0)
    await expect(page.locator('.ledger-row').nth(3).locator('.value-section')).toHaveCount(0)
  })

  test('below 1100px Esc and a press on the ledger close the overlaid panel; focus lands in the editor', async ({
    page,
  }) => {
    await page.setViewportSize({ width: 1024, height: 720 })
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await expect(panel(page)).toBeVisible()

    // Esc from the editor.
    await page.keyboard.press('Escape')
    await expect(panel(page)).toHaveCount(0)
    await expect(toggle(page)).toHaveAttribute('aria-pressed', 'false')
    await expect(page.locator('.ledger-input')).toBeFocused()

    // A press on the ledger (the rows the panel does not cover).
    await page.keyboard.press('ControlOrMeta+Period')
    await expect(panel(page)).toBeVisible()
    await page.locator('.ledger-input').click({ position: { x: 100, y: 40 } })
    await expect(panel(page)).toHaveCount(0)

    // Esc with focus inside the panel: focus goes to the editor, not <body>.
    await toggle(page).click()
    await expect(panel(page)).toBeVisible()
    await panel(page).locator('button').first().focus()
    await page.keyboard.press('Escape')
    await expect(panel(page)).toHaveCount(0)
    await expect(page.locator('.ledger-input')).toBeFocused()

    // The header toggle still opens and closes it: its own press is not an
    // outside press (or the click would reopen what the press just closed).
    await toggle(page).click()
    await expect(panel(page)).toBeVisible()
    await toggle(page).click()
    await expect(panel(page)).toHaveCount(0)
  })

  test('at 1280px the panel sits beside the ledger and Esc leaves it open', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await expect(panel(page)).toBeVisible()
    await page.keyboard.press('Escape')
    await page.locator('.ledger-input').click({ position: { x: 100, y: 40 } })
    await expect(panel(page)).toBeVisible()
  })
})

test.describe('Status bar', () => {
  test('status bar shows Ln/Col and line count; selecting two lines shows Sum and Average', async ({ page }) => {
    await page.goto('/')
    const items = statusBar(page).locator('.status-item')
    // An empty sheet: where the caret is, and no line count.
    await expect(items.first()).toHaveText('Ln 1, Col 1')
    await expect(statusBar(page)).not.toContainText('line')

    await fillSheet(page, KITCHEN)
    await expect(items.nth(0)).toHaveText('Ln 19, Col 38')
    await expect(items.nth(1)).toHaveText('19 lines')

    // Lines 6 and 7 (cabinets, countertop) selected with the keyboard: the
    // selection ends at column 0 of line 8, which does not count.
    await page.keyboard.press(DOC_START)
    for (let i = 0; i < 5; i += 1) await page.keyboard.press('ArrowDown')
    await expect(items.nth(0)).toHaveText('Ln 6, Col 1')
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Shift+ArrowDown')
    await expect(items.nth(0)).toHaveText('2 lines selected')
    await expect(items.nth(1)).toHaveText('Sum 8,246.00 USD')
    await expect(items.nth(2)).toHaveText('Average 4,123.00 USD')
    // A selection across lines has no current row.
    await expect(page.locator('.ledger-row.current')).toHaveCount(0)

    // Collapsing the selection brings the caret figures back.
    await page.keyboard.press('ArrowRight')
    await expect(items.nth(0)).toHaveText('Ln 8, Col 1')
    await expect(items.nth(1)).toHaveText('19 lines')
  })

  test('save state reads Saving… then Saved on this device', async ({ page, context }) => {
    await page.goto('/')
    const save = statusBar(page).locator('.status-save')
    await expect(save).toHaveText('Saved on this device')
    await expect(save).toHaveClass(/status-save-ok/)

    await page.locator('.ledger-input').click(LINE_ONE)
    await page.keyboard.type('2 + 3')
    await expect(save).toHaveText('Saving…')
    await expect(save).toHaveClass(/status-save-pending/)
    await expect(save).toHaveText('Saved on this device')
    await expect(save).toHaveClass(/status-save-ok/)

    // Offline: sheets live on this device, so it still saves, and says so.
    await context.setOffline(true)
    await expect(save).toHaveText('Saved on this device. Offline.')
    await expect(save).toHaveClass(/status-save-offline/)
    await context.setOffline(false)
    await expect(save).toHaveText('Saved on this device')
  })

  test('the rates age shows only on a sheet that converts currencies', async ({ page }) => {
    const CORS = { 'access-control-allow-origin': '*' }
    await page.route('https://api.coingecko.com/**', (route) => {
      const ids = (new URL(route.request().url()).searchParams.get('ids') ?? '').split(',')
      return route.fulfill({ json: Object.fromEntries(ids.map((id) => [id, { usd: 42000 }])), headers: CORS })
    })
    await page.route('https://api.frankfurter.dev/**', (route) => {
      const to = new URL(route.request().url()).searchParams.get('to') ?? ''
      return route.fulfill({ json: { rates: { [to]: 0.5 }, date: '2026-09-30' }, headers: CORS })
    })
    await page.clock.install()
    const bitcoin = page.waitForResponse((res) => res.url().includes('ids=bitcoin'))
    await page.goto('/')
    await bitcoin

    // Dollars are a unit, not a conversion: no rates line.
    await fillSheet(page, ['coffee = $5'])
    await expect(statusBar(page)).toContainText('Ln 1, Col 12')
    await expect(statusBar(page).locator('.status-rates')).toHaveCount(0)

    // A currency word goes through the rates: now it says how old they are.
    await page.keyboard.press('Enter')
    await page.keyboard.type('0.5 BTC')
    await expect(statusBar(page).locator('.status-rates')).toHaveText('Rates updated just now · Powered by CoinGecko')
    await page.clock.fastForward('14:00')
    await expect(statusBar(page).locator('.status-rates')).toHaveText('Rates updated 14 min ago · Powered by CoinGecko')
  })

})

test.describe('Summary follow-ups (QA round 3)', () => {
  test('accessible names: a section button names its action, and the TOTAL dash is read as No total', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    const materials = panel(page).getByRole('button', { name: 'Materials 64%, go to line 5' })
    await expect(materials).toBeVisible()
    await materials.click()
    expect(await caretLine(page)).toEqual({ line: 5, col: 0 })

    // Select All leaves the "# Kitchen remodel" name line, so the new rows start on line 2.
    await page.locator('.ledger-input').press('ControlOrMeta+A')
    await page.keyboard.press('Backspace')
    await page.keyboard.insertText(['## A', 'rent = $1,500', 'food = $600', '## B', 'total = rent + food'].join('\n'))
    const totalBlock = panel(page).getByRole('region', { name: 'Total' })
    await expect(totalBlock).toMatchAriaSnapshot(`
      - heading "Total" [level=2]
    `)
    await expect(totalBlock.locator('.summary-total-number')).toHaveText('2,100.00')
    await expect(panel(page).getByRole('button', { name: 'A, go to line 2' })).toBeVisible()
  })

  test('line.line1 is an error, so $5 / $6 / line.line1 + $1 totals 11.00, never 17.00', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['$5', '$6', 'line.line1 + $1'])
    // Move the caret off the bad line: the line being typed is not an issue
    await page.keyboard.press(DOC_START)
    await expect(panel(page).locator('.summary-total-number')).toHaveText('11.00')
    await expect(panel(page).locator('.summary-issue')).toHaveCount(1)
  })

  test('sub-cent rows: three 1 JPY to USD total 0.0192, and with three $10 / 3 rows 9.9964', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['1 JPY to USD', '1 JPY to USD', '1 JPY to USD'])
    await expect(page.locator('.ledger-row .value-number')).toHaveText(['0.0064', '0.0064', '0.0064'])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('0.0192')
    await page.locator('.ledger-input').press('ControlOrMeta+A')
    await page.keyboard.press('Backspace')
    await page.keyboard.insertText(['$10 / 3', '$10 / 3', '$10 / 3', '1 JPY to USD'].join('\n'))
    await expect(page.locator('.ledger-row .value-number')).toHaveText(['3.33', '3.33', '3.33', '0.0064'])
    await expect(panel(page).locator('.summary-total-number')).toHaveText('9.9964')
  })
})
