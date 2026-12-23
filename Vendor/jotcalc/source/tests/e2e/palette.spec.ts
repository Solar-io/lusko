import { expect, test } from './fixtures'
import type { Locator, Page } from '@playwright/test'

/**
 * Command palette e2e (phase 6: P1-P5, D6's ⌘K button; Palette artboards),
 * against the built app.
 *
 * Each test starts from empty storage: one empty sheet. Sheets are made the
 * way a person makes them, and every expected value is written out by hand.
 */

/** A click on line 1: on an empty sheet the example list covers the middle of the editor. */
const LINE_ONE = { position: { x: 100, y: 14 } }
const LINE_START = process.platform === 'darwin' ? 'Meta+ArrowLeft' : 'Home'
const LINE_END = process.platform === 'darwin' ? 'Meta+ArrowRight' : 'End'

async function typeLines(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) await page.keyboard.press('Enter')
    await page.keyboard.type(lines[i])
  }
}

async function newSheet(page: Page, lines: string[]) {
  const before = await page.locator('.sheet-row').count()
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(page.locator('.sheet-row')).toHaveCount(before + 1)
  await expect(page.locator('.ledger-input')).toHaveValue('')
  await typeLines(page, lines)
}

const palette = (page: Page) => page.getByRole('dialog', { name: 'Command palette' })
const search = (page: Page) => palette(page).getByRole('combobox', { name: 'Search or run a command' })
const group = (page: Page, name: 'Actions' | 'Sheets' | 'Insert') => palette(page).getByRole('group', { name })
const options = (scope: Locator) => scope.getByRole('option')
const title = (page: Page) => page.locator('header.sheet-header').getByRole('heading', { level: 1 })

test.describe('Command palette', () => {
  test('⌘K opens, typing "exp" lists the four export actions, ↓ moves, ↵ runs and a download starts', async ({
    page,
  }) => {
    await page.goto('/')
    await typeLines(page, ['# Expense report Q3', 'mileage = 412 * $0.67'])
    await newSheet(page, ['# Lisbon trip', 'nights = 6', '// shared expenses, split evenly'])
    await newSheet(page, ['# Kitchen remodel', 'permit = $340'])

    await page.keyboard.press('ControlOrMeta+k')
    await expect(palette(page)).toBeVisible()
    await expect(search(page)).toBeFocused()
    await page.keyboard.type('exp')

    // The Palette artboard: four export actions (the sheet ones name the open
    // sheet), the Expense sheet by name, Lisbon by a line of its text, exp(x).
    const actions = options(group(page, 'Actions'))
    await expect(actions).toHaveText([
      /^Export sheet as CSVKitchen remodel/,
      /^Export sheet as JSONKitchen remodel/,
      /^Export sheet as HTMLKitchen remodel/,
      /^Export all sheets as a backup3 sheets/,
    ])
    await expect(options(group(page, 'Sheets'))).toHaveText([
      /^Expense report Q3/,
      /^Lisbon trip\/\/ shared expenses, split evenly/,
    ])
    await expect(options(group(page, 'Insert'))).toHaveText(['exp(x)e raised to the power of x'])

    // The first row is highlighted; ↓ moves the highlight, focus stays in the field.
    await expect(actions.nth(0)).toHaveAttribute('aria-selected', 'true')
    await page.keyboard.press('ArrowDown')
    await expect(actions.nth(1)).toHaveAttribute('aria-selected', 'true')
    await expect(actions.nth(0)).toHaveAttribute('aria-selected', 'false')
    await expect(search(page)).toHaveAttribute('aria-activedescendant', (await actions.nth(1).getAttribute('id')) ?? '')
    await expect(search(page)).toBeFocused()

    // ↵ runs the highlighted row, not the first one.
    const download = page.waitForEvent('download')
    await page.keyboard.press('Enter')
    expect((await download).suggestedFilename()).toBe('Kitchen_remodel.json')
    await expect(palette(page)).toHaveCount(0)
  })

  test('Esc closes the palette and focus returns to the editor', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await typeLines(page, ['rent = 2150', 'rent * 12'])
    await page.keyboard.press(LINE_START)

    // From the header button (D6), which holds focus while the palette is open.
    const button = page.locator('header.sheet-header').getByRole('button', { name: /^Search or run a command/ })
    await button.click()
    await expect(palette(page)).toBeVisible()
    await expect(search(page)).toBeFocused()
    await page.keyboard.press('Escape')
    await expect(palette(page)).toHaveCount(0)
    await expect(input).toBeFocused()
    // The caret is where it was: the next key lands at the start of line 2.
    await page.keyboard.type('a')
    await expect(input).toHaveValue('rent = 2,150\narent × 12')

    // ⌘K opens it from the editor and ⌘K closes it again, back to the editor,
    // caret and all, even after typing in the search field.
    await page.keyboard.press('ControlOrMeta+k')
    await expect(search(page)).toBeFocused()
    await page.keyboard.type('zz')
    await page.keyboard.press('ControlOrMeta+k')
    await expect(palette(page)).toHaveCount(0)
    await expect(input).toBeFocused()
    await page.keyboard.type('b')
    await expect(input).toHaveValue('rent = 2,150\nabrent × 12')
  })

  test('a sheet result opens that sheet; an Insert result lands at the caret', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await typeLines(page, ['# Rent', 'rent = 2150'])
    await newSheet(page, ['# Trip', 'nights = 6', '144'])

    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('rent')
    await expect(options(palette(page))).toHaveText([/^Rent/])
    await page.keyboard.press('Enter')
    await expect(title(page)).toHaveText('Rent')
    await expect(input).toHaveValue('# Rent\nrent = 2,150')
    await expect(input).toBeFocused()

    // Back to Trip (a click on its row this time), caret at the start of "144".
    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('trip')
    await options(group(page, 'Sheets')).first().click()
    await expect(title(page)).toHaveText('Trip')
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('ArrowDown')

    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('sqrt')
    // The only match, so it is highlighted (the ↵ badge is part of its text).
    await expect(options(palette(page))).toHaveText(['sqrt(x)square root↵'])
    await page.keyboard.press('Enter')
    await expect(palette(page)).toHaveCount(0)
    // The name and its bracket go in at the caret, and the caret follows them.
    await expect(input).toHaveValue('# Trip\nnights = 6\nsqrt(144')
    await expect(input).toBeFocused()
    expect(await input.evaluate((el) => (el as HTMLTextAreaElement).selectionStart)).toBe(23)
    await page.keyboard.press(LINE_END)
    await page.keyboard.type(')')
    await expect(page.locator('.ledger-row').nth(2).locator('.value-number')).toHaveText('12')
  })

  test('matched text is wrapped in a highlight element', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Expense report Q3', 'mileage = 412 * $0.67'])
    await newSheet(page, ['# Lisbon trip', '// shared expenses, split evenly'])

    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('exp')
    const marks = palette(page).locator('[role="option"] mark.match')
    // Four action titles, the Expense name, the Lisbon line, exp(x).
    await expect(marks).toHaveText(['Exp', 'Exp', 'Exp', 'Exp', 'Exp', 'exp', 'exp'])
    await expect(options(group(page, 'Actions')).first().locator('mark.match')).toHaveText('Exp')
    await expect(options(group(page, 'Sheets')).nth(1).locator('.palette-row-snippet mark.match')).toHaveText('exp')
    // Drawn in the accent text colour and weight (dark: #B4BEFE).
    await page.emulateMedia({ colorScheme: 'dark' })
    const style = await marks.first().evaluate((el) => {
      const computed = getComputedStyle(el)
      return { color: computed.color, weight: computed.fontWeight, background: computed.backgroundColor }
    })
    expect(style).toEqual({ color: 'rgb(180, 190, 254)', weight: '600', background: 'rgba(0, 0, 0, 0)' })

    // No match says so, and ↵ then does nothing.
    await page.keyboard.press('ControlOrMeta+a')
    await page.keyboard.type('zzz')
    await expect(options(palette(page))).toHaveCount(0)
    await expect(palette(page).getByRole('status')).toHaveText('Nothing matches “zzz”.')
    await page.keyboard.press('Enter')
    await expect(palette(page)).toBeVisible()
  })

  test('every checklist action runs from the palette', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await typeLines(page, ['# Trip budget', 'flights = 2 * $412'])

    /** ⌘K, type, check the first row is the action meant, ↵. */
    const run = async (query: string, first: RegExp) => {
      await page.keyboard.press('ControlOrMeta+k')
      await expect(search(page)).toBeFocused()
      await page.keyboard.type(query)
      await expect(options(palette(page)).first()).toHaveText(first)
      await page.keyboard.press('Enter')
      await expect(palette(page)).toHaveCount(0)
    }

    const exports: Array<[string, RegExp, string]> = [
      ['as CSV', /^Export sheet as CSV/, 'Trip_budget.csv'],
      ['as JSON', /^Export sheet as JSON/, 'Trip_budget.json'],
      ['as HTML', /^Export sheet as HTML/, 'Trip_budget.html'],
    ]
    expect(exports).toHaveLength(3)
    for (const [query, row, file] of exports) {
      const download = page.waitForEvent('download')
      await run(query, row)
      expect((await download).suggestedFilename()).toBe(file)
    }

    const backup = page.waitForEvent('download')
    await run('backup', /^Export all sheets as a backup/)
    expect((await backup).suggestedFilename()).toMatch(/^jotcalc-backup-\d{4}-\d{2}-\d{2}\.json$/)

    // Import lives in Settings only: the palette has no import command.
    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('import')
    await expect(search(page)).toHaveValue('import')
    await expect(options(palette(page)).filter({ hasText: /Import/ })).toHaveCount(0)
    await page.keyboard.press('Escape')
    await expect(palette(page)).toHaveCount(0)

    await run('new sheet', /^New sheet/)
    await expect(page.locator('.sheet-row')).toHaveCount(2)
    await expect(page.locator('.ledger-input')).toHaveValue('')
    await expect(page.locator('.ledger-input')).toBeFocused()

    const html = page.locator('html')
    await run('light theme', /^Switch to the light theme/)
    await expect(html).toHaveAttribute('data-theme', 'light')
    await run('dark theme', /^Switch to the dark theme/)
    await expect(html).toHaveAttribute('data-theme', 'dark')
    await run('system theme', /^Match the system theme/)
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-theme-v4'))).toBe(
      '{"state":{"mode":"auto","lightTheme":"honey","darkTheme":"dusk"},"version":0}',
    )

    await run('sidebar', /^Show or hide the sidebar/)
    await expect(page.locator('aside.sidebar')).toHaveCount(0)
    await run('sidebar', /^Show or hide the sidebar/)
    await expect(page.locator('aside.sidebar')).toBeVisible()

    // The new sheet is empty: no panel, so nothing to show or hide (old
    // defect 9). With a line in it the palette flips the stored choice.
    await page.keyboard.press('ControlOrMeta+k')
    await page.keyboard.type('summary')
    await expect(search(page)).toHaveValue('summary')
    await expect(options(palette(page)).filter({ hasText: /^Show or hide the summary/ })).toHaveCount(0)
    await page.keyboard.press('Escape')
    await typeLines(page, ['5'])
    await run('summary', /^Show or hide the summary/)
    expect(JSON.parse((await page.evaluate(() => localStorage.getItem('jotcalc-ui-v1'))) ?? '{}').state).toEqual({
      sidebarHidden: false,
      summaryOpen: false,
    })

    await run('settings', /^Open settings/)
    await expect(page.getByRole('dialog', { name: 'Settings' })).toBeVisible()
  })
})
