import { expect, test, newReturningContext } from './fixtures'
import type { Locator, Page } from '@playwright/test'

/**
 * Phone e2e (phase 8: M1-M7), run by the "Phone Chrome" project only
 * (playwright.config.ts): 390x844, touch, Chrome's mobile emulation, against
 * the built app.
 *
 * Every number is written out by hand from the MobileEditor and MobileSheets
 * artboards and the build plan (section 2.6 and "Phase 8"): app bar 52, rows
 * 32 at 14px with the text 16px in, total bar 44, token strip 44, keypad five
 * columns of 46px rows with 6px gaps, touch targets at least 44. None is read
 * back from the stylesheet or the components.
 *
 * What this cannot prove: Chrome's emulation has no on-screen keyboard, so
 * `inputmode` is checked as an attribute and the keyboard switch as focus and
 * layout. How iOS and Android keyboards respond needs a real phone.
 */

const LINE_END = process.platform === 'darwin' ? 'Meta+ArrowRight' : 'End'
const LINE_START = process.platform === 'darwin' ? 'Meta+ArrowLeft' : 'Home'
const ROW = 32

/** Line 1 of the editor: on an empty sheet the example list sits lower down. */
const LINE_ONE = { position: { x: 100, y: ROW / 2 } }
const onLine = (line: number) => ({ position: { x: 100, y: ROW * (line - 1) + ROW / 2 } })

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

/** Put a whole sheet into the empty editor in one input event, as a paste does. */
async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').tap(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

const keypad = (page: Page) => page.getByRole('group', { name: 'Keypad' })
const key = (page: Page, name: string) => keypad(page).getByRole('button', { name, exact: true })
const strip = (page: Page) => page.getByRole('toolbar', { name: 'Insert a name or unit' })
const appBar = (page: Page) => page.locator('header.app-bar')
const sheetList = (page: Page) => page.locator('aside.sidebar-phone')
const totalBar = (page: Page) => page.locator('button.total-bar')

const box = (locator: Locator) =>
  locator.evaluate((el) => {
    const rect = el.getBoundingClientRect()
    return { left: rect.left, right: rect.right, top: rect.top, bottom: rect.bottom, width: rect.width, height: rect.height }
  })

const css = (locator: Locator, property: string) =>
  locator.evaluate((el, prop) => getComputedStyle(el).getPropertyValue(prop), property)

/** Horizontal extent of the text painted inside an element (text nodes only, not the caret mirror). */
async function textExtent(locator: Locator) {
  return locator.evaluate((el) => {
    const walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT)
    let left = Infinity
    let right = -Infinity
    let rects = 0
    while (walker.nextNode()) {
      const node = walker.currentNode
      if (node.parentElement?.closest('.caret-track')) continue
      const range = document.createRange()
      range.selectNodeContents(node)
      for (const rect of Array.from(range.getClientRects())) {
        left = Math.min(left, rect.left)
        right = Math.max(right, rect.right)
        rects += 1
      }
    }
    return { left, right, rects }
  })
}

/** Where the textarea's caret is (1-based line), and whether it has focus. */
const caret = (page: Page) =>
  page.locator('.ledger-input').evaluate((el) => {
    const area = el as HTMLTextAreaElement
    const before = area.value.slice(0, area.selectionStart)
    return {
      line: before.split('\n').length,
      offset: area.selectionStart,
      focused: document.activeElement === area,
    }
  })

type Target = { name: string; width: number; height: number }

/** Size of every control a selector matches, named for the failure message. */
async function targets(page: Page, selector: string): Promise<Target[]> {
  return page.locator(selector).evaluateAll((elements) =>
    elements.map((el) => {
      const rect = el.getBoundingClientRect()
      const name = el.getAttribute('aria-label') || (el.textContent ?? '').trim().slice(0, 30) || el.className
      return { name, width: rect.width, height: rect.height }
    }),
  )
}

test.describe('Phone layout (M1, M2)', () => {
  test('at 390px there is no sidebar, no gutter number and no value rule; app bar, total bar, token strip and keypad are visible', async ({ page }) => {
    await page.goto('/')
    expect(page.viewportSize()).toEqual({ width: 390, height: 844 })
    await fillSheet(page, KITCHEN)

    // One view: the editor. No desktop chrome at all.
    await expect(page.locator('aside.sidebar')).toHaveCount(0)
    await expect(page.locator('header.sheet-header')).toHaveCount(0)
    await expect(page.locator('footer.status-bar')).toHaveCount(0)
    await expect(page.locator('.summary-panel')).toHaveCount(0)

    // Rows without line numbers and without the value rule.
    const rows = page.locator('.ledger-row')
    await expect(rows.first().locator('.row-number-handle')).toBeHidden()
    await expect(page.locator('.value-rule')).toBeHidden()

    // App bar: 52 tall across the top, the live title between its buttons.
    await expect(appBar(page)).toBeVisible()
    expect(await box(appBar(page))).toMatchObject({ top: 0, height: 52, width: 390 })
    await expect(appBar(page).getByRole('heading', { level: 1 })).toHaveText('Kitchen remodel')

    // Rows: 32 tall at 14px, the text 16px in, the value and its unit ending
    // 16px from the right edge.
    expect(await css(rows.nth(5), 'height')).toBe('32px')
    expect(await css(page.locator('.ledger-input'), 'font-size')).toBe('14px')
    expect(await css(page.locator('.ledger-input'), 'padding-left')).toBe('16px')
    const text = await textExtent(rows.nth(5).locator('.row-expression'))
    expect(text.rects).toBeGreaterThan(0)
    expect(Math.abs(text.left - 16)).toBeLessThanOrEqual(0.5)
    await expect(rows.nth(5).locator('.value-number')).toHaveText('5,390.00')
    await expect(rows.nth(5).locator('.value-unit')).toHaveText('USD')
    const value = await textExtent(rows.nth(5).locator('.value-cell'))
    expect(Math.abs(value.right - 374)).toBeLessThanOrEqual(0.5)
    const number = await box(rows.nth(5).locator('.value-number'))
    const unit = await box(rows.nth(5).locator('.value-unit'))
    expect(number.right).toBeLessThanOrEqual(unit.left)

    // Bottom up: keypad (6 + 5 x 46 + 4 x 6 + 6 = 266), token strip (1 + 44),
    // total bar (44), and the rows fill what is left under the app bar.
    const pad = await box(keypad(page))
    expect(pad).toMatchObject({ bottom: 844, height: 266, width: 390 })
    const tokens = await box(strip(page))
    expect(tokens).toMatchObject({ bottom: pad.top, height: 45 })
    const total = await box(totalBar(page))
    expect(total).toMatchObject({ bottom: tokens.top, height: 44 })
    const ledger = await box(page.locator('main.ledger'))
    expect(ledger).toMatchObject({ top: 52, bottom: total.top })
    await expect(totalBar(page)).toContainText('15,152.00 USD')
    await expect(strip(page).getByRole('button').first()).toHaveText('start')

    // Keypad: 23 keys on five 70.8px columns; 0 spans two, enter two rows.
    const keys = keypad(page).getByRole('button')
    await expect(keys).toHaveCount(23)
    const seven = await box(key(page, '7'))
    expect(seven.height).toBe(46)
    expect(Math.abs(seven.width - 70.8)).toBeLessThanOrEqual(0.5)
    const zero = await box(key(page, '0'))
    expect(Math.abs(zero.width - 147.6)).toBeLessThanOrEqual(0.5)
    const enter = await box(key(page, 'New line'))
    expect(enter.height).toBe(98)
    expect(Math.abs(enter.right - 384)).toBeLessThanOrEqual(0.5)
    // Light (the context's colour scheme): number keys white, operators the
    // control border colour, enter the primary button.
    expect(await css(key(page, '7'), 'background-color')).toBe('rgb(255, 255, 255)')
    expect(await css(key(page, 'Multiply'), 'background-color')).toBe('rgb(214, 209, 197)')
    expect(await css(key(page, 'New line'), 'background-color')).toBe('rgb(27, 26, 22)')
  })

  test('767px is phone, 768px is desktop', async ({ page }) => {
    await page.setViewportSize({ width: 767, height: 844 })
    await page.goto('/')
    const row = page.locator('.ledger-row').first()
    await expect(row).toBeVisible()
    // What mounts (useIsPhone) ...
    await expect(appBar(page)).toBeVisible()
    await expect(keypad(page)).toBeVisible()
    await expect(page.locator('header.sheet-header')).toHaveCount(0)
    await expect(page.locator('aside.sidebar')).toHaveCount(0)
    // ... and how the ledger is laid out (the @media block) agree.
    await expect(row.locator('.row-number-handle')).toBeHidden()
    await expect(page.locator('.value-rule')).toBeHidden()
    expect(await css(row, 'grid-template-columns')).toMatch(/^2px [\d.]+px [\d.]+px$/)
    expect(await css(row, 'height')).toBe('32px')

    await page.setViewportSize({ width: 768, height: 844 })
    await expect(page.locator('header.sheet-header')).toBeVisible()
    await expect(page.locator('aside.sidebar')).toBeVisible()
    await expect(page.locator('footer.status-bar')).toBeVisible()
    await expect(appBar(page)).toHaveCount(0)
    await expect(keypad(page)).toHaveCount(0)
    await expect(row.locator('.row-number-handle')).toBeVisible()
    await expect(page.locator('.value-rule')).toBeVisible()
    expect(await css(row, 'grid-template-columns')).toMatch(/^48px [\d.]+px 158px 72px$/)
    expect(await css(row, 'height')).toBe('28px')
  })

  test('caret and rendered glyphs agree with the textarea at 390px (mono and sans)', async ({ browser }) => {
    const fonts = [
      { id: 'mono', family: /^"IBM Plex Mono"/ },
      { id: 'sans', family: /^"IBM Plex Sans"/ },
    ]
    expect(fonts).toHaveLength(2)
    const typed = ['## Rent and bills', 'rent = $2150', 'line2 * 12 + 40', 'total = (rent + Tax) * 2']
    const stored = ['## Rent and bills', 'rent = $2,150', 'line2 × 12 + 40', 'total = (rent + Tax) × 2']

    for (const font of fonts) {
      // The context takes the phone project's viewport, touch and baseURL.
      const context = await newReturningContext(browser)
      await context.addInitScript((id) => {
        localStorage.setItem('jotcalc-editor-prefs', JSON.stringify({ state: { font: id, size: 15 }, version: 0 }))
      }, font.id)
      const page = await context.newPage()
      await page.goto('/')
      expect(page.viewportSize()?.width).toBe(390)
      await expect(page.locator('html')).toHaveAttribute('data-editor-font', font.id)

      const input = page.locator('.ledger-input')
      await input.tap(LINE_ONE)
      for (let i = 0; i < typed.length; i += 1) {
        if (i > 0) await key(page, 'New line').tap()
        await page.keyboard.type(typed[i])
      }
      await expect(input).toHaveValue(stored.join('\n'))
      const rows = page.locator('.ledger-row')
      await expect(rows).toHaveCount(4)
      await page.evaluate(() => document.fonts.ready)
      expect(await css(input, 'font-family'), font.id).toMatch(font.family)

      /** Where the textarea draws `text`: a probe span in its computed font at its text origin. */
      const probe = (text: string) =>
        input.evaluate((el, value) => {
          const area = el as HTMLTextAreaElement
          const style = getComputedStyle(area)
          const span = document.createElement('span')
          const copied = [
            'fontFamily',
            'fontSize',
            'fontWeight',
            'fontStyle',
            'fontStretch',
            'fontKerning',
            'fontVariantLigatures',
            'fontVariantNumeric',
            'fontFeatureSettings',
            'fontOpticalSizing',
            'letterSpacing',
            'wordSpacing',
            'textRendering',
          ] as const
          for (const property of copied) span.style[property] = style[property]
          span.style.position = 'fixed'
          span.style.top = '0'
          span.style.whiteSpace = 'pre'
          span.style.visibility = 'hidden'
          const origin =
            area.getBoundingClientRect().left +
            parseFloat(style.borderLeftWidth) +
            parseFloat(style.paddingLeft) -
            area.scrollLeft
          span.style.left = `${origin}px`
          span.textContent = value
          document.body.appendChild(span)
          const rect = span.getBoundingClientRect()
          span.remove()
          return { left: rect.left, right: rect.right }
        }, text)

      for (let i = 0; i < stored.length; i += 1) {
        const label = `${font.id} line ${i + 1}`
        const want = await probe(stored[i])
        const painted = await textExtent(rows.nth(i).locator('.row-expression'))
        expect(painted.rects, label).toBeGreaterThan(0)
        expect(Math.abs(painted.left - want.left), `${label}: text start`).toBeLessThanOrEqual(0.5)
        expect(Math.abs(painted.right - want.right), `${label}: text end`).toBeLessThanOrEqual(0.5)

        await input.click(onLine(i + 1))
        await page.keyboard.press(LINE_END)
        await expect(rows.nth(i)).toHaveClass(/current/)
        const mark = rows.nth(i).locator('.ledger-caret')
        await expect(mark).toHaveCount(1)
        const end = await box(mark)
        expect(Math.abs((end.left + end.right) / 2 - want.right), `${label}: caret at end`).toBeLessThanOrEqual(0.5)

        await page.keyboard.press(LINE_START)
        for (let step = 0; step < 5; step += 1) await page.keyboard.press('ArrowRight')
        const prefix = await probe(stored[i].slice(0, 5))
        const mid = await box(mark)
        expect(Math.abs((mid.left + mid.right) / 2 - prefix.right), `${label}: caret at column 5`).toBeLessThanOrEqual(0.5)
      }
      await context.close()
    }
  })
})

test.describe('Keypad and token strip (M4, M5)', () => {
  test('keypad 1 2 * 4 enter yields "12 × 4" and 48 on line 1 and moves to line 2', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    // The keypad is the keyboard: no system keyboard while it is up.
    await expect(input).toHaveAttribute('inputmode', 'none')

    for (const name of ['1', '2', 'Multiply', '4', 'New line']) await key(page, name).tap()

    await expect(input).toHaveValue('12 × 4\n')
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(2)
    await expect(rows.nth(0).locator('.value-number')).toHaveText('48')
    await expect(rows.nth(1)).toHaveClass(/current/)
    // The editor never lost focus to a key, and the caret is on line 2.
    expect(await caret(page)).toEqual({ line: 2, offset: 7, focused: true })
    // Keypad input never opens autocomplete.
    await expect(page.locator('.autocomplete')).toHaveCount(0)
  })

  test('delete removes the character before the caret, or the selection', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    for (const name of ['1', '2', '3']) await key(page, name).tap()
    await expect(input).toHaveValue('123')

    // Caret between 2 and 3: delete takes the 2, not the last character.
    await page.keyboard.press('ArrowLeft')
    await key(page, 'Delete').tap()
    await expect(input).toHaveValue('13')
    expect(await caret(page)).toEqual({ line: 1, offset: 1, focused: true })

    // A selection goes whole.
    await page.keyboard.press(LINE_END)
    await page.keyboard.press(process.platform === 'darwin' ? 'Shift+Meta+ArrowLeft' : 'Shift+Home')
    await key(page, 'Delete').tap()
    await expect(input).toHaveValue('')
  })

  test('an operator key on an empty line continues from the valued line above', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    // A valued line, an empty line, then the empty line the key lands on.
    for (const name of ['1', '2', 'New line', 'New line']) await key(page, name).tap()
    await expect(input).toHaveValue('12\n\n')
    await key(page, 'Add').tap()
    await key(page, '3').tap()
    await expect(input).toHaveValue('12\n\nline1 + 3')
    await expect(page.locator('.ledger-row').nth(2).locator('.value-number')).toHaveText('15')
    expect(await caret(page)).toEqual({ line: 3, offset: 13, focused: true })
  })

  test('keypad enter and delete renumber the lineN references below them', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['200', 'line1 + 1'])
    await page.keyboard.press(process.platform === 'darwin' ? 'Meta+ArrowUp' : 'Control+Home')
    await key(page, 'New line').tap()
    await expect(input).toHaveValue('\n200\nline2 + 1')
    await key(page, 'Delete').tap()
    await expect(input).toHaveValue('200\nline1 + 1')
    await expect(page.locator('.ledger-row').nth(1).locator('.value-number')).toHaveText('201')
  })

  test('a token strip chip inserts the variable at the caret', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['rate = 12', '', 'hours = 3'])
    const input = page.locator('.ledger-input')
    const chips = strip(page).getByRole('button')
    await expect(chips).toHaveText(['rate', 'hours'])

    // Caret on the empty middle line, not at the end of the sheet.
    await input.tap(onLine(2))
    expect(await caret(page)).toMatchObject({ line: 2, focused: true })
    await chips.filter({ hasText: 'rate' }).tap()
    await expect(input).toHaveValue('rate = 12\nrate\nhours = 3')
    // A chip is not typing: no autocomplete for the name it put in.
    await expect(page.locator('.autocomplete')).toHaveCount(0)

    await key(page, 'Multiply').tap()
    await chips.filter({ hasText: 'hours' }).tap()
    await expect(input).toHaveValue('rate = 12\nrate × hours\nhours = 3')
    await expect(page.locator('.ledger-row').nth(1).locator('.value-number')).toHaveText('36')
    expect(await caret(page)).toEqual({ line: 2, offset: 22, focused: true })
  })

  test('ABC hands over to the system keyboard; 123 brings the keypad back', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    await key(page, '7').tap()
    await expect(input).toHaveAttribute('inputmode', 'none')

    await key(page, 'Switch to text keyboard').tap()
    await expect(keypad(page)).toHaveCount(0)
    await expect(input).toHaveAttribute('inputmode', 'text')
    expect(await caret(page)).toEqual({ line: 1, offset: 1, focused: true })
    // The strip is now the bottom edge, and leads with the way back.
    const back = strip(page).getByRole('button', { name: 'Switch to keypad' })
    await expect(back).toHaveText('123')
    expect((await box(strip(page))).bottom).toBe(844)
    await page.keyboard.type('+2')
    await expect(input).toHaveValue('7 + 2')

    await back.tap()
    await expect(keypad(page)).toBeVisible()
    await expect(input).toHaveAttribute('inputmode', 'none')
    expect(await caret(page)).toEqual({ line: 1, offset: 5, focused: true })
    await key(page, '0').tap()
    await expect(input).toHaveValue('7 + 20')
  })
})

test.describe('Total bar and summary (M3)', () => {
  test('the total bar opens the summary', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    await expect(totalBar(page)).toContainText('Total')
    await expect(totalBar(page).locator('.total-bar-figure')).toHaveText('15,152.00 USD')

    await totalBar(page).tap()
    const sheet = page.getByRole('dialog', { name: 'Sheet summary' })
    await expect(sheet).toBeVisible()
    // Full height and full width, 12px under the top.
    expect(await box(sheet)).toMatchObject({ top: 12, bottom: 844, width: 390 })
    await expect(sheet.locator('.summary-total-number')).toHaveText('15,152.00')
    await expect(sheet.locator('.summary-caption')).toHaveText('8 values in 3 sections. 1 line skipped.')
    await expect(sheet.locator('.summary-section-name')).toHaveText(['Materials', 'Labor', 'Fees'])
    await expect(sheet.locator('.summary-issue-reason')).toHaveText(['dumpster is not defined'])

    // A section closes the sheet and puts the caret on its line.
    await sheet.getByRole('button', { name: /^Labor/ }).tap()
    await expect(sheet).toHaveCount(0)
    expect(await caret(page)).toMatchObject({ line: 11, focused: true })

    // And the close button closes it.
    await totalBar(page).tap()
    await expect(sheet).toBeVisible()
    await sheet.getByRole('button', { name: 'Close summary' }).tap()
    await expect(sheet).toHaveCount(0)
  })

  test('the total bar reads Mixed units when the values are in more than one unit', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['run = 5 km', 'shoes = $120'])
    await expect(totalBar(page).locator('.total-bar-mixed')).toHaveText('Mixed units')
    await expect(totalBar(page).locator('.total-bar-figure')).toHaveCount(0)
  })

  test('the total bar is named without a stray space before the comma', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['run = 5 km', 'shoes = $120'])
    await expect(totalBar(page)).toHaveAccessibleName('Total Mixed units, open the summary')
    await page.locator('.ledger-input').evaluate((el) => {
      const area = el as HTMLTextAreaElement
      area.focus()
      area.select()
    })
    await page.keyboard.insertText('shoes = $120\nlaces = $5')
    await expect(totalBar(page)).toHaveAccessibleName('Total 125.00 USD, open the summary')
  })

  test('the total bar leaves out restatements: 300.00 EUR, not Mixed units', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['stay = 3 × €100', 'stay', 'stay in USD'])
    await expect(totalBar(page).locator('.total-bar-figure')).toHaveText('300.00 EUR')
    await expect(totalBar(page).locator('.total-bar-mixed')).toHaveCount(0)
  })

  test('the total bar leaves out unitless helpers: 840.00 EUR, not Mixed units', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['nights = 6', 'hotel = 6 × €140', 'hotel in USD'])
    await expect(totalBar(page).locator('.total-bar-figure')).toHaveText('840.00 EUR')
    await expect(totalBar(page).locator('.total-bar-mixed')).toHaveCount(0)
  })

  test('a line another line uses counts through that line: the bar shows 840.00 EUR', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['nights = 6', 'hotel = nights × €140', 'hotel in USD'])
    await expect(totalBar(page).locator('.total-bar-figure')).toHaveText('840.00 EUR')
    await totalBar(page).tap()
    const sheet = page.getByRole('dialog', { name: 'Sheet summary' })
    await expect(sheet.locator('.summary-total-number')).toHaveText('840.00')
    await expect(sheet.locator('.summary-caption')).toHaveText('1 value.')
  })
})

test.describe('Sheet list (M6)', () => {
  test('the sheets button opens the full-screen list; choosing a sheet returns to the editor', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['# Groceries', 'milk = $3'])

    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    await expect(sheetList(page)).toBeVisible()
    expect(await box(sheetList(page))).toMatchObject({ top: 0, left: 0, width: 390, height: 844 })
    await expect(appBar(page)).toBeHidden()
    await expect(sheetList(page).getByRole('heading', { level: 1 })).toHaveText('Sheets')

    // New sheet: straight into the editor, on an empty sheet.
    await sheetList(page).getByRole('button', { name: 'New sheet' }).tap()
    await expect(sheetList(page)).toHaveCount(0)
    await expect(appBar(page).getByRole('heading', { level: 1 })).toHaveText('Untitled')
    await expect(page.locator('.ledger-input')).toHaveValue('')
    await fillSheet(page, ['# Rent', 'rent = $2150'])

    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    const recent = sheetList(page).locator('section.sidebar-group')
    await expect(recent.locator('.sheet-row-name')).toHaveText(['Rent', 'Groceries'])
    await expect(recent.locator('.sidebar-group-count')).toHaveText('2')
    await expect(sheetList(page).locator('.sheets-saved')).toHaveText('Saved on this device')

    // Search, then choose.
    await sheetList(page).getByRole('textbox', { name: 'Search sheets' }).fill('milk')
    await expect(sheetList(page).locator('.sheet-row-name')).toHaveText(['Groceries'])
    await sheetList(page).locator('.sheet-row', { hasText: 'Groceries' }).tap()

    await expect(sheetList(page)).toHaveCount(0)
    await expect(appBar(page)).toBeVisible()
    await expect(appBar(page).getByRole('heading', { level: 1 })).toHaveText('Groceries')
    await expect(page.locator('.ledger-input')).toHaveValue('# Groceries\nmilk = $3')
    expect(await caret(page)).toEqual({ line: 1, offset: 0, focused: true })
  })
})

test.describe('Touch targets (M7)', () => {
  test('every interactive control in the app bar, keypad, token strip and list is at least 44px in both axes', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)

    const found: Target[] = []
    found.push(...(await targets(page, '.app-bar button, button.total-bar, .token-strip button, .keypad button')))
    await appBar(page).getByRole('button', { name: 'More sheet actions' }).tap()
    await expect(page.getByRole('menu', { name: 'Sheet actions' })).toBeVisible()
    found.push(...(await targets(page, '.app-bar [role="menuitem"]')))
    await page.keyboard.press('Escape')

    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    await expect(sheetList(page)).toBeVisible()
    // The search field's target is its whole box, not the bare input.
    found.push(...(await targets(page, '.sidebar-phone button, .sheets-search')))

    // 3 app bar + total bar + 11 chips + 23 keys + 6 menu items + settings,
    // search, 1 row and New sheet.
    expect(found.length).toBeGreaterThan(20)
    const small = found.filter((target) => target.width < 44 || target.height < 44)
    expect(small, JSON.stringify(small)).toEqual([])
  })

  test('the palette, settings and summary controls are at least 44px on a phone', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, KITCHEN)
    const found: Target[] = []

    await appBar(page).getByRole('button', { name: 'Search or run a command' }).tap()
    const palette = page.getByRole('dialog', { name: 'Command palette' })
    await expect(palette).toBeVisible()
    await expect(palette.getByRole('combobox')).toBeFocused()
    // 16px text, so iOS does not zoom into the field.
    expect(await css(palette.getByRole('combobox'), 'font-size')).toBe('16px')
    found.push(...(await targets(page, '.palette-dialog [role="option"], .palette-search')))
    await page.keyboard.press('Escape')
    await expect(palette).toHaveCount(0)

    await totalBar(page).tap()
    found.push(...(await targets(page, '.summary-sheet-dialog button')))
    await page.getByRole('button', { name: 'Close summary' }).tap()

    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    await sheetList(page).getByRole('button', { name: 'Settings' }).tap()
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await expect(settings).toBeVisible()
    expect((await box(settings)).top).toBe(12)
    found.push(...(await targets(page, '.settings-dialog button')))

    expect(found.length).toBeGreaterThan(20)
    const small = found.filter((target) => target.width < 44 || target.height < 44)
    expect(small, JSON.stringify(small)).toEqual([])
  })

  test('typing a title on the system keyboard, then leaving it, brings the keypad back', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    await key(page, 'Switch to text keyboard').tap()
    await expect(input).toHaveAttribute('inputmode', 'text')
    await page.keyboard.type('# Trip budget')
    await expect(appBar(page).getByRole('heading', { level: 1 })).toHaveText('Trip budget')

    // Leave the sheet (the editor loses focus) and come back to it.
    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    await sheetList(page).locator('.sheet-row-name', { hasText: 'Trip budget' }).tap()
    await input.tap(LINE_ONE)

    await expect(keypad(page)).toBeVisible()
    await expect(input).toHaveAttribute('inputmode', 'none')
    await expect(strip(page).getByRole('button', { name: 'Switch to keypad' })).toHaveCount(0)
  })

  test('with the system keyboard up, the token strip and its 123 chip sit inside the visual viewport, just above the keyboard', async ({ page }) => {
    // Chrome's emulation has no keyboard, so stand in for iOS: a visual
    // viewport 500px tall that the browser has panned 100px down the page
    // (the layout viewport stays 844 tall).
    await page.addInitScript(() => {
      const target = new EventTarget()
      const fake = Object.assign(target, { height: 844, width: 390, offsetTop: 0, offsetLeft: 0, scale: 1 })
      Object.defineProperty(window, 'visualViewport', { value: fake, configurable: true })
      ;(window as unknown as { __keyboard: (height: number, top: number) => void }).__keyboard = (height, top) => {
        fake.height = height
        fake.offsetTop = top
        target.dispatchEvent(new Event('resize'))
      }
    })
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    await key(page, 'Switch to text keyboard').tap()
    await page.evaluate(() =>
      (window as unknown as { __keyboard: (height: number, top: number) => void }).__keyboard(500, 100),
    )

    const back = strip(page).getByRole('button', { name: 'Switch to keypad' })
    await expect(back).toBeVisible()
    const stripBox = await box(strip(page))
    // Visible area: 100 to 600. The strip is its bottom edge, flush with the keyboard.
    expect(stripBox.bottom).toBe(600)
    expect(stripBox.top).toBeGreaterThanOrEqual(100)
    const chip = await box(back)
    const hit = await page.evaluate(
      ([x, y]) => document.elementFromPoint(x, y)?.getAttribute('aria-label'),
      [chip.left + chip.width / 2, chip.top + chip.height / 2],
    )
    expect(hit).toBe('Switch to keypad')
    await page.screenshot({ path: '/tmp/acid-strip-above-keyboard.png' })
    await back.tap()
    await expect(keypad(page)).toBeVisible()
    await expect(input).toHaveAttribute('inputmode', 'none')
  })

  test('Return at the end of a heading on the system keyboard brings the keypad back; other lines keep the system keyboard', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    await key(page, 'Switch to text keyboard').tap()
    await page.keyboard.type('rent = 5')
    await page.keyboard.press('Enter')
    await expect(input).toHaveAttribute('inputmode', 'text')
    await expect(keypad(page)).toHaveCount(0)

    await page.keyboard.type('## Costs')
    await page.keyboard.press('Enter')
    await expect(keypad(page)).toBeVisible()
    await expect(input).toHaveAttribute('inputmode', 'none')
    await expect(input).toHaveValue('rent = 5\n## Costs\n')
    expect(await caret(page)).toEqual({ line: 3, offset: 18, focused: true })
    await key(page, '7').tap()
    await expect(input).toHaveValue('rent = 5\n## Costs\n7')
  })

  test('a late blur from the ABC switch (iOS delivers it after the refocus) does not drop the system keyboard', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.tap(LINE_ONE)
    await key(page, 'Switch to text keyboard').tap()
    await expect(input).toHaveAttribute('inputmode', 'text')
    await page.keyboard.type('# Title')
    await page.keyboard.press('Enter')
    await expect(keypad(page)).toBeVisible()
    await key(page, 'Switch to text keyboard').tap()
    await expect(input).toHaveAttribute('inputmode', 'text')

    // The editor has focus again; a blur event still arrives for the switch.
    await input.evaluate((el) => {
      if (document.activeElement !== el) throw new Error('editor not focused')
      el.dispatchEvent(new FocusEvent('focusout', { bubbles: true }))
    })
    await page.waitForTimeout(50)
    await expect(input).toHaveAttribute('inputmode', 'text')
    await expect(keypad(page)).toHaveCount(0)

    // Really leaving the editor still brings the keypad back.
    await input.evaluate((el) => (el as HTMLElement).blur())
    await expect(keypad(page)).toBeVisible()
    await expect(input).toHaveAttribute('inputmode', 'none')
  })
})

test.describe('First-run notice and problem report', () => {
  test.describe('on a fresh profile', () => {
    test.use({ disclaimerSeen: false })

    test('the notice fits the screen, Got it is a 44px touch target and the editor is usable after', async ({ page }) => {
      await page.goto('/')
      const notice = page.getByRole('dialog', { name: 'About using JotCalc' })
      await expect(notice).toBeVisible()
      const frame = await box(notice)
      expect(frame.top).toBe(12)
      expect(frame.left).toBeGreaterThanOrEqual(0)
      expect(frame.right).toBeLessThanOrEqual(390)
      expect(frame.bottom).toBeLessThanOrEqual(844)
      const got = await box(notice.getByRole('button', { name: 'Got it' }))
      expect(got.height).toBeGreaterThanOrEqual(44)
      await notice.getByRole('button', { name: 'Got it' }).tap()
      await expect(notice).toHaveCount(0)

      const input = page.locator('.ledger-input')
      await input.tap(LINE_ONE)
      await key(page, '7').tap()
      await expect(input).toHaveValue('7')
    })
  })

  test('a build without report settings shows no Report a problem in Settings', async ({ page }) => {
    await page.goto('/')
    await appBar(page).getByRole('button', { name: 'Open sheets' }).tap()
    await sheetList(page).getByRole('button', { name: 'Settings' }).tap()
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await expect(settings).toBeVisible()
    await expect(settings.getByRole('button', { name: 'Report a problem' })).toHaveCount(0)
  })
})
