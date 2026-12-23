import { expect, test } from './fixtures'

/**
 * The engine reads the editor's text, not the keys: the ledger groups digits
 * and spaces operators as you type. These lines are typed one key at a time
 * into the real ledger and the value cell is read back
 * (ADR-20260930-011, -014, -015).
 */

/** Line 1 of an empty sheet (the example list sits mid-editor; see rates.spec.ts) */
const LINE_ONE = { position: { x: 100, y: 14 } }

const cases: Array<[keys: string, text: string, value: string]> = [
  ['sqrt(4096)', 'sqrt(4096)', '64'],
  ['max(1000,2000)', 'max(1000,2000)', '2,000'],
  ['1e-7', '1e-7', '0.0000001'],
  ['2026-12-25', '2026-12-25', 'Dec 25 2026'],
  // A ratio of two amounts is a plain number (ADR-20260930-022)
  ['$10 / $5', '$10 ÷ $5', '2'],
  // Unit-aware math (ADR-20260930-018 … -025), typed as the editor rewrites it
  ['48 in', '48 in', '48'],
  ['5 km + 500 m', '5 km + 500 m', '5.5'],
  ['$25/h * 40 h', '$25 ÷ h × 40 h', '1,000.00'],
  ['100 °F to °C', '100 °F to °C', '37.78'],
  ['1 h 30 min', '1 h 30 min', '1 h 30 min'],
  ['60 mph to km/h', '60 mph to km ÷ h', '96.56'],
  // QA round 1 (2026-10-01): bits stay bits, exact results stay exact, glued units on grouped numbers
  ['5 Mb/s to Mbps', '5 Mb ÷ s to Mbps', '5'],
  ['500 GB at 100 Mb/s', '500 GB at 100 Mb ÷ s', '11 h 6 min 40 s'],
  ['1 km + 4 m', '1 km + 4 m', '1.004'],
  ['1000kb to mb', '1,000kb to mb', '1'],
  // QA round 2 (2026-10-01): no float noise; times still scale
  ['0.1 + 0.2 - 0.3', '0.1 + 0.2 − 0.3', '0'],
  ['2 h * 3', '2 h × 3', '6 h'],
  // QA round 3: half away from zero
  ['round(-2.5)', 'round( − 2.5)', '-3'],
  // QA round 4: too long to show exactly, so scientific rather than invented zeros
  ['2^60', '2^60', '1.15292150460685e18'],
]

/** Typed lines the engine refuses, and what the value cell says (QA round 2) */
const refused: Array<[keys: string, text: string, error: RegExp]> = [
  // The editor spaces 12/25 into a division; 0.48 must not become days
  ['12/25 + 1 day', '12 ÷ 25 + 1 day', /unit/i],
  ['90 min + 5', '90 min + 5', /unit/i],
  ['5 pb/s', '5 pb ÷ s', /pb\/s|ambiguous|could be/i],
  ['5 mb per s', '5 mb per s', /mb per s|ambiguous|could be/i],
  // QA round 3
  ['max(1 h, 2)', 'max(1 h, 2)', /unit/i],
  ['12345678901234567890', '12,345,678,901,234,567,890', /too many digits/i],
  // A day count × 24 is still days; hours come from `to h` (Solar-io 2026-10-01, ADR-018 addendum)
  ['3 days*24', '3 days × 24', /day count times 24 is still in days/i],
  // …and a day count ÷ 7 is still days; weeks come from `to weeks`
  ['14 days/7', '14 days ÷ 7', /day count divided by 7 is still in days/i],
]

test.describe('Typed math reaches the engine', () => {
  for (const [keys, text, value] of cases) {
    test(`${keys} typed key by key shows ${value}`, async ({ page }) => {
      await page.goto('/')
      const input = page.locator('.ledger-input')
      await input.click(LINE_ONE)
      await page.keyboard.type(keys, { delay: 10 })
      await expect(input).toHaveValue(text)
      await expect(page.locator('.value-cell .ink').first()).toHaveText(value)
    })
  }

  for (const [keys, text, error] of refused) {
    test(`${keys} typed key by key is refused, not a number`, async ({ page }) => {
      await page.goto('/')
      const input = page.locator('.ledger-input')
      const row = page.locator('.ledger-row').first()
      await input.click(LINE_ONE)
      await page.keyboard.type(keys, { delay: 10 })
      await expect(input).toHaveValue(text)
      await input.blur()
      await expect(row.locator('.value-error')).toHaveCount(1)
      await expect(row.locator('.value-cell')).toContainText(error)
      await expect(row.locator('.value-number')).toHaveCount(0)
    })
  }

  test('days until 12/25/2026 + 1 day typed is 87 days on Sep 30 2026 (QA round 3)', async ({ page }) => {
    await page.clock.install({ time: new Date('2026-09-30T12:00:00') })
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('days until 12/25/2026 + 1 day', { delay: 10 })
    await expect(input).toHaveValue('days until 12/25/2026 + 1 day')
    await expect(page.locator('.ledger-row').first()).toContainText('87 days')
  })

  test('typing inside double quotes keeps the thousands comma: "2,150.00 USD" (QA round 2)', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('"2,150.00 USD"', { delay: 10 })
    await expect(input).toHaveValue('"2,150.00 USD"')
    // Backspace just after the quoted comma removes the comma itself
    await page.keyboard.press('Home')
    for (let i = 0; i < 3; i += 1) await page.keyboard.press('ArrowRight')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('"2150.00 USD"')
  })

  test('Backspace and Delete inside a grouped number regroup it', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('10000', { delay: 10 })
    await expect(input).toHaveValue('10,000')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('1,000')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('1,000')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('100')
    // Delete (forward) at the start of 12,345: 2,345, then 345
    await page.keyboard.press('Backspace')
    await page.keyboard.press('Backspace')
    await page.keyboard.press('Backspace')
    await page.keyboard.type('12345', { delay: 10 })
    await expect(input).toHaveValue('12,345')
    await page.keyboard.press('Home')
    await page.keyboard.press('Delete')
    await expect(input).toHaveValue('2,345')
    await page.keyboard.press('Delete')
    await expect(input).toHaveValue('345')
  })
})

/** Where the textarea's caret is, as an offset */
const caretAt = (page: import('@playwright/test').Page) =>
  page.locator('.ledger-input').evaluate((el) => (el as HTMLTextAreaElement).selectionStart)

test.describe('Editing inside grouped numbers and dates (QA round 3)', () => {
  test('cutting "234" out of 1,234,567 regroups it to 1,567', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('1234567', { delay: 10 })
    await expect(input).toHaveValue('1,234,567')
    await page.keyboard.press('Home')
    await page.keyboard.press('ArrowRight')
    await page.keyboard.press('ArrowRight')
    for (let i = 0; i < 3; i += 1) await page.keyboard.press('Shift+ArrowRight')
    await page.keyboard.press('ControlOrMeta+X')
    await expect(input).toHaveValue('1,567')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('1,567')
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('234')
  })

  test('Delete before a group comma removes only the comma; Backspace after one does the same', async ({
    page,
  }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('1000', { delay: 10 })
    await expect(input).toHaveValue('1,000')
    await page.keyboard.press('Home')
    await page.keyboard.press('ArrowRight')
    // 1|,000 then Delete: the comma goes, every digit stays
    await page.keyboard.press('Delete')
    await expect(input).toHaveValue('1000')
    expect(await caretAt(page)).toBe(1)
    await expect(page.locator('.value-cell .ink').first()).toHaveText('1,000')
    // 1,|000 then Backspace: the same, from the other side
    await page.keyboard.press('ControlOrMeta+a')
    await page.keyboard.press('Backspace')
    await page.keyboard.type('1000', { delay: 10 })
    await expect(input).toHaveValue('1,000')
    await page.keyboard.press('Home')
    await page.keyboard.press('ArrowRight')
    await page.keyboard.press('ArrowRight')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('1000')
    expect(await caretAt(page)).toBe(1)
  })

  test('a point typed inside 10,000 after 10,0 gives 100.00, caret after the point', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('10000', { delay: 10 })
    await expect(input).toHaveValue('10,000')
    await page.keyboard.press('ArrowLeft')
    await page.keyboard.press('ArrowLeft')
    await page.keyboard.type('.', { delay: 10 })
    await expect(input).toHaveValue('100.00')
    expect(await caretAt(page)).toBe(4)
    await expect(page.locator('.value-cell .ink').first()).toHaveText('100')
  })

  test('the year of 12/25/2026 + 1 week edited mid-line stays a date: Backspace, then 7', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('12/25/2026 + 1 week', { delay: 10 })
    await expect(input).toHaveValue('12/25/2026 + 1 week')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('Jan 1 2027')
    await page.keyboard.press('Home')
    for (let i = 0; i < 10; i += 1) await page.keyboard.press('ArrowRight')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('12/25/202 + 1 week')
    expect(await caretAt(page)).toBe(9)
    await page.keyboard.type('7', { delay: 10 })
    await expect(input).toHaveValue('12/25/2027 + 1 week')
    expect(await caretAt(page)).toBe(10)
    await page.keyboard.press('End')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('Jan 1 2028')
  })

  test('2026-13-5 typed key by key is an invalid date, not 2,008', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('2026-13-5 ', { delay: 10 })
    await expect(input).toHaveValue('2026-13-5 ')
    // While the caret is on the line it shows …; leaving it shows the error
    await expect(page.locator('.ledger-row').first().locator('.value-pending')).toHaveText('…')
    await input.blur()
    await expect(page.locator('.ledger-row').first()).not.toContainText('2,008')
    await expect(page.locator('.ledger-row').first().locator('.value-cell')).toContainText(/invalid date|not a date/i)
  })

  test('Backspace at the end of due = 12/25/2026 is a short-year error, not 0.002376; then 7 is Dec 25 2027 (ADR-20260930-028)', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    const row = page.locator('.ledger-row').first()
    await input.click(LINE_ONE)
    // Typing the year key by key: … at 12/25/20 and 12/25/202, never the error
    await page.keyboard.type('due = 12/25/20', { delay: 10 })
    await expect(input).toHaveValue('due = 12/25/20')
    await expect(row.locator('.value-pending')).toHaveText('…')
    await expect(row.locator('.value-error')).toHaveCount(0)
    await page.keyboard.type('2', { delay: 10 })
    await expect(input).toHaveValue('due = 12/25/202')
    await expect(row.locator('.value-pending')).toHaveText('…')
    await expect(row.locator('.value-error')).toHaveCount(0)
    await page.keyboard.type('6', { delay: 10 })
    await expect(input).toHaveValue('due = 12/25/2026')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('Dec 25 2026')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('due = 12/25/202')
    // While the caret is still at the end of the year: …, never the division
    await expect(row).not.toContainText('0.002376')
    await expect(row.locator('.value-pending')).toHaveText('…')
    await expect(row.locator('.value-error')).toHaveCount(0)
    // After blur: the error
    await input.blur()
    await expect(input).toHaveValue('due = 12/25/202')
    await expect(row).not.toContainText('0.002376')
    await expect(row.locator('.value-cell')).toContainText(/short year/i)
    // Back to the end of the year, then 7
    await input.click(LINE_ONE)
    await page.keyboard.press('End')
    await page.keyboard.type('7', { delay: 10 })
    await expect(input).toHaveValue('due = 12/25/2027')
    await expect(page.locator('.value-cell .ink').first()).toHaveText('Dec 25 2027')
  })
})
