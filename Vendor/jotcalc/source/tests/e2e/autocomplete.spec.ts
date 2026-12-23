import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * Autocomplete e2e (phase 7: A1, A2), against the built app.
 *
 * The sheet is the Focus artboard's Lisbon trip with one change: the room
 * rate is written `stay = €828` rather than derived from `138 EUR`. A
 * currency WORD goes through the exchange rates (and the engine's open
 * question 4, build plan section 4), so its value would depend on the network;
 * the `€` symbol does not, and it shows the artboard's `828.00 EUR`.
 */

const LISBON = [
  '# Lisbon trip',
  'nights = 6',
  'travelers = 2',
  'stay = €828',
  'flights = travelers × $412',
  '',
  '// shared expenses, split evenly',
  'shared = $640',
]

const LINE_ONE = { position: { x: 100, y: 14 } }
const DOC_START = process.platform === 'darwin' ? 'Meta+ArrowUp' : 'Control+Home'
const LINE_END = process.platform === 'darwin' ? 'Meta+ArrowRight' : 'End'

async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

const suggestions = (page: Page) => page.getByRole('listbox', { name: 'Suggestions' })

/** 1-based line and 0-based column of the textarea's caret. */
function caret(page: Page) {
  return page.locator('.ledger-input').evaluate((el) => {
    const area = el as HTMLTextAreaElement
    const before = area.value.slice(0, area.selectionStart)
    return { line: before.split('\n').length, col: before.length - before.lastIndexOf('\n') - 1 }
  })
}

const lastLine = async (page: Page) => (await page.locator('.ledger-input').inputValue()).split('\n').at(-1)

test.describe('Autocomplete', () => {
  test('typing s lists shared and stay with values, then functions', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, LISBON)
    await expect(suggestions(page)).toHaveCount(0)
    await page.keyboard.press('Enter')
    await page.keyboard.type('(flights + shared + s')

    // Opens while typing: variables first with the values the ledger shows,
    // then functions with what they do.
    const list = suggestions(page)
    await expect(list).toBeVisible()
    const options = list.getByRole('option')
    await expect(options).toHaveCount(4)
    await expect(options.locator('.autocomplete-name')).toHaveText(['shared', 'stay', 'sqrt(x)', 'sin(x)'])
    await expect(options.locator('.autocomplete-detail')).toHaveText(['640.00 USD', '828.00 EUR', 'square root', 'sine'])
    await expect(list.getByRole('group', { name: 'Variables' }).getByRole('option')).toHaveCount(2)
    await expect(list.getByRole('group', { name: 'Functions' }).getByRole('option')).toHaveCount(2)
    // The typed prefix is the highlighted part of every option.
    await expect(options.locator('.autocomplete-match')).toHaveText(['s', 's', 's', 's'])

    // Focus stays in the editor, which points at the highlighted option.
    const input = page.locator('.ledger-input')
    await expect(input).toBeFocused()
    await expect(options.nth(0)).toHaveAttribute('aria-selected', 'true')
    expect(await input.getAttribute('aria-activedescendant')).toBe(await options.nth(0).getAttribute('id'))

    // Under the caret's row (4px below it), the option text starting at the caret.
    const row = await page.locator('.ledger-row.current').boundingBox()
    const popup = await page.locator('.autocomplete').boundingBox()
    const caretBox = await page.locator('.ledger-caret').boundingBox()
    const name = await options.nth(0).locator('.autocomplete-name').boundingBox()
    expect(Math.abs((popup?.y ?? 0) - ((row?.y ?? 0) + (row?.height ?? 0) + 4))).toBeLessThanOrEqual(1)
    expect(Math.abs((name?.x ?? 0) - ((caretBox?.x ?? 0) + (caretBox?.width ?? 0) / 2))).toBeLessThanOrEqual(1)
    expect(popup?.width).toBe(320)

    // Typing on narrows the list.
    await page.keyboard.type('q')
    await expect(options).toHaveCount(1)
    await expect(options.locator('.autocomplete-name')).toHaveText(['sqrt(x)'])
  })

  test('Tab inserts the highlighted item and replaces the fragment', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, LISBON)
    await page.keyboard.press('Enter')
    await page.keyboard.type('(flights + shared + s')
    const options = suggestions(page).getByRole('option')
    await expect(options).toHaveCount(4)

    // ↓ moves the highlight, not the caret.
    await page.keyboard.press('ArrowDown')
    await expect(options.nth(1)).toHaveAttribute('aria-selected', 'true')
    expect(await caret(page)).toEqual({ line: 9, col: 21 })

    await page.keyboard.press('Tab')
    await expect(suggestions(page)).toHaveCount(0)
    expect(await lastLine(page)).toBe('(flights + shared + stay')
    await expect(page.locator('.ledger-input')).toBeFocused()
    expect(await caret(page)).toEqual({ line: 9, col: 24 })

    // A function comes with its opening bracket, the caret inside it.
    await page.keyboard.type(' + sq')
    await expect(suggestions(page).getByRole('option')).toHaveCount(1)
    await page.keyboard.press('Tab')
    expect(await lastLine(page)).toBe('(flights + shared + stay + sqrt(')
    expect(await caret(page)).toEqual({ line: 9, col: 32 })

    // A press on an option inserts it too, and the editor keeps focus.
    await page.keyboard.type('sh')
    await suggestions(page).getByRole('option', { name: /shared/ }).click()
    expect(await lastLine(page)).toBe('(flights + shared + stay + sqrt(shared')
    await expect(page.locator('.ledger-input')).toBeFocused()

    // Enter is never taken by the popup: it stays a newline.
    await page.keyboard.type(')) × tr')
    await expect(suggestions(page).getByRole('option')).toHaveText([/^travelers/, /^trunc/])
    await page.keyboard.press('Enter')
    await expect(suggestions(page)).toHaveCount(0)
    expect(await page.locator('.ledger-input').inputValue()).toBe(
      [...LISBON, '(flights + shared + stay + sqrt(shared)) × tr', ''].join('\n'),
    )
    expect(await caret(page)).toEqual({ line: 10, col: 0 })
  })

  test('Esc dismisses; ↓ with the popup closed moves the caret to the next line', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['shared = 640', 'stay = 828', '', 'shared + stay'])
    await expect(suggestions(page)).toHaveCount(0)

    // Moving the caret never opens it: only typing does.
    await page.keyboard.press(DOC_START)
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('ArrowDown')
    expect(await caret(page)).toEqual({ line: 3, col: 0 })
    await page.keyboard.type('s')
    await expect(suggestions(page).getByRole('option')).toHaveCount(4)

    // Open: ↓ moves the highlight and the caret stays put.
    await page.keyboard.press('ArrowDown')
    expect(await caret(page)).toEqual({ line: 3, col: 1 })

    // Esc puts it away and changes nothing else.
    await page.keyboard.press('Escape')
    await expect(suggestions(page)).toHaveCount(0)
    expect(await page.locator('.ledger-input').inputValue()).toBe('shared = 640\nstay = 828\ns\nshared + stay')

    // Closed: ↓ is the textarea's again, and the caret goes to the next line.
    await page.keyboard.press('ArrowDown')
    expect((await caret(page)).line).toBe(4)
    await expect(page.locator('.ledger-row').nth(3)).toHaveClass(/current/)
    await expect(suggestions(page)).toHaveCount(0)

    // Coming back to the fragment does not reopen it; typing on does.
    await page.keyboard.press('ArrowUp')
    await page.keyboard.press(LINE_END)
    expect(await caret(page)).toEqual({ line: 3, col: 1 })
    await expect(suggestions(page)).toHaveCount(0)
    await page.keyboard.type('t')
    await expect(suggestions(page).getByRole('option')).toHaveText([/^stay/])

    // Esc with nothing open does nothing (it no longer toggles a list).
    await page.keyboard.press('Escape')
    await expect(suggestions(page)).toHaveCount(0)
    await page.keyboard.press('Escape')
    await expect(suggestions(page)).toHaveCount(0)
    expect(await page.locator('.ledger-input').inputValue()).toBe('shared = 640\nstay = 828\nst\nshared + stay')
  })
})
