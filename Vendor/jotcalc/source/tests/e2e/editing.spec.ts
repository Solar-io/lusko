import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * Where to click to put the caret in an empty sheet: on line 1. The middle of
 * the editor is not free on an empty sheet: the example list (N2) sits there,
 * above the textarea, and a click on it inserts an example.
 */
const LINE_ONE = { position: { x: 100, y: 14 } }

/**
 * The ledger's typing path runs through src/lib/editPipeline.ts. The unit
 * tests cover the functions; this covers the wiring: real keystrokes in the
 * real textarea reach `applyEdit` and `operatorPrepend`, and the caret lands
 * where the next keystroke belongs.
 */

test.describe('Ledger editing pipeline', () => {
  test('typing 2*3 shows 2 × 3 and 6; + on the next line prepends line1', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)

    await page.keyboard.type('2*3')
    await expect(input).toHaveValue('2 × 3')
    const values = page.locator('.value-cell .ink')
    await expect(values.first()).toHaveText('6')

    // The caret followed the expansion: the next character lands at the end,
    // not inside the inserted spacing.
    await page.keyboard.type('0')
    await expect(input).toHaveValue('2 × 30')
    await expect(values.first()).toHaveText('60')

    await page.keyboard.press('Enter')
    await page.keyboard.type('+4')
    await expect(input).toHaveValue('2 × 30\nline1 + 4')
    await expect(values.nth(1)).toHaveText('64')
  })
})

const MOD = process.platform === 'darwin' ? 'Meta' : 'Control'
const LINE_START = process.platform === 'darwin' ? 'Meta+ArrowLeft' : 'Home'
const DOC_START = process.platform === 'darwin' ? 'Meta+ArrowUp' : 'Control+Home'

/** Put a whole sheet into the empty editor in one input event, as a paste does. */
async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

test.describe('QA fixes (2026-09-30)', () => {
  test('// typed at column 1 of a line with text makes it a note, not line3 ÷ ÷', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['# Repro', 'a = 10', 'b = 20'])
    await page.keyboard.press(LINE_START)
    await page.keyboard.type('//')
    await expect(page.locator('.ledger-input')).toHaveValue('# Repro\na = 10\n//b = 20')
  })

  test('⌘/ never inserts text: not on the title, not on an empty line', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['# Kitchen remodel', 'a = 10', ''])
    await page.keyboard.press(`${MOD}+/`)
    await page.keyboard.press('Escape')
    await expect(input).toHaveValue('# Kitchen remodel\na = 10\n')
    await input.focus()
    await page.keyboard.press(DOC_START)
    await page.keyboard.press(`${MOD}+/`)
    await page.keyboard.press('Escape')
    await expect(input).toHaveValue('# Kitchen remodel\na = 10\n')
  })

  test('an operator on an empty line continues from the valued line above, and ⌘Z takes it back', async ({
    page,
  }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['a = 5', 'b = 7', '', '// note', ''])
    await page.keyboard.type('+')
    await expect(input).toHaveValue('a = 5\nb = 7\n\n// note\nline2 + ')
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('a = 5\nb = 7\n\n// note\n')
  })

  test('/ on an empty line below a value shows the muted … while still typing, never an error', async ({ page }) => {
    await page.goto('/')
    const rows = page.locator('.ledger-row')
    await fillSheet(page, ['5', ''])
    // Record every value the new line's cell shows, not only the last one:
    // QA saw the error for one frame before the … replaced it.
    await page.evaluate(() => {
      const shown: string[] = []
      ;(window as unknown as { shown: string[] }).shown = shown
      new MutationObserver(() => {
        const cell = document.querySelectorAll('.ledger-row')[1]?.querySelector('.value-cell')
        shown.push(cell?.textContent ?? '')
      }).observe(document.body, { subtree: true, childList: true, characterData: true })
    })
    await page.keyboard.type('/')
    await expect(rows.nth(1).locator('.value-pending')).toHaveText('…')
    const shown = await page.evaluate(() => (window as unknown as { shown: string[] }).shown)
    expect(shown.length).toBeGreaterThan(0)
    expect(shown.filter((text) => text.includes("can't"))).toEqual([])
    await expect(page.locator('.ledger-input')).toHaveValue('5\nline1 ÷ ')
    await expect(rows.nth(1).locator('.value-pending')).toHaveText('…')
    await expect(rows.nth(1).locator('.value-error')).toHaveCount(0)
  })

  test('⌘-click scrub on rent = $2,150 scrubs 2,150 and keeps its format', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['rent = $2,150'])
    await input.click({ position: { x: 100, y: 14 }, modifiers: [MOD === 'Meta' ? 'Meta' : 'Control'] })
    const slider = page.getByRole('slider', { name: 'Scrub number' })
    await expect(slider).toHaveValue('2150')
    await slider.focus()
    await page.keyboard.press('ArrowRight')
    await expect(input).toHaveValue('rent = $2,151')
  })

  test('start = Oct 12 2026, then start + 6 weeks shows Nov 23 2026 (Main artboard)', async ({ page }) => {
    await page.goto('/')
    const values = page.locator('.value-cell .ink')
    await fillSheet(page, ['start = Oct 12 2026', 'start + 6 weeks'])
    await expect(values.nth(0)).toHaveText('Oct 12 2026')
    await expect(values.nth(1)).toHaveText('Nov 23 2026')
  })
})

const LINE_END = process.platform === 'darwin' ? 'Meta+ArrowRight' : 'End'
const REDO = process.platform === 'darwin' ? 'Meta+Shift+z' : 'Control+Shift+z'

/**
 * ADR-20260930-003: `lineN` follows its line through inserts, deletes, moves
 * and pastes, and one ⌘Z takes back an edit together with the renumbering it
 * caused.
 */
test.describe('lineN references follow their line', () => {
  test('Enter above a referenced line renumbers the reference; ⌘Z undoes both, ⇧⌘Z redoes both', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    const rows = page.locator('.ledger-row')
    await fillSheet(page, ['200', 'line1 + 1'])
    await expect(rows.nth(1).locator('.value-number')).toHaveText('201')

    await page.keyboard.press(DOC_START)
    await page.keyboard.press('Enter')
    await expect(input).toHaveValue('\n200\nline2 + 1')
    await expect(rows.nth(2).locator('.value-number')).toHaveText('201')

    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('200\nline1 + 1')
    await page.keyboard.press(REDO)
    await expect(input).toHaveValue('\n200\nline2 + 1')
  })

  test('deleting the referenced line turns the reference into line0 with a plain-words error', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['200', '300', 'line2 × 2'])
    // Select from the end of line 1 to the end of line 2, and delete: line 2 goes.
    await page.keyboard.press(DOC_START)
    await page.keyboard.press(LINE_END)
    await page.keyboard.press('Shift+ArrowDown')
    await page.keyboard.press('Backspace')
    await expect(input).toHaveValue('200\nline0 × 2')
    await expect(page.locator('.ledger-row').nth(1).locator('.value-error-text')).toHaveText(
      'The line this referred to was deleted',
    )
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('200\n300\nline2 × 2')
  })

  test('a paste of whole lines above shifts the reference; the pasted text keeps its own', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['200', 'line1 + 1'])
    await page.keyboard.press(DOC_START)
    await page.keyboard.insertText('a = 1\nb = line1\n')
    await expect(input).toHaveValue('a = 1\nb = line1\n200\nline3 + 1')
    await expect(page.locator('.ledger-row').nth(3).locator('.value-number')).toHaveText('201')
  })

  test('a gutter drag moves the line and the reference follows it; ⌘Z puts both back', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['200', 'x = 5', 'line1 + 1'])
    const handles = page.locator('.row-number-handle')
    await expect(handles).toHaveCount(3)
    await handles.nth(0).dragTo(page.locator('.row-number').nth(2))
    await expect(input).toHaveValue('x = 5\nline3 + 1\n200')
    await expect(page.locator('.ledger-row').nth(1).locator('.value-number')).toHaveText('201')
    await input.focus()
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('200\nx = 5\nline1 + 1')
  })

  test('// notes and # headings keep their text', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['# line2 plan', '200', '// line2 is rent', 'line2 + 1'])
    await page.keyboard.press(DOC_START)
    await page.keyboard.press(LINE_END)
    await page.keyboard.press('Enter')
    await expect(input).toHaveValue('# line2 plan\n\n200\n// line2 is rent\nline3 + 1')
  })
})

type CaretFrame = { value: string; caret: string | null }

test.describe('Caret after an insert from a keydown handler', () => {
  test('Tab accepting a suggestion never draws the caret at the old column, not even for a frame', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    // One input event, as a paste or a keyboard's text replacement delivers
    // it: the textarea's own caret is then the one React last saw moving.
    await fillSheet(page, ['shared = 5', 'sh'])
    await expect(page.getByRole('listbox')).toBeVisible()
    await expect(page.locator('.ledger-row').nth(1).locator('.caret-track')).toHaveText('sh')

    // Record the text and line 2's caret mirror after every DOM change.
    await page.evaluate(() => {
      const seen: CaretFrame[] = []
      ;(window as unknown as { seen: CaretFrame[] }).seen = seen
      new MutationObserver(() => {
        const area = document.querySelector<HTMLTextAreaElement>('.ledger-input')
        const track = document.querySelectorAll('.ledger-row')[1]?.querySelector('.caret-track')
        seen.push({ value: area?.value ?? '', caret: track ? track.textContent : null })
      }).observe(document.body, { subtree: true, childList: true, characterData: true, attributes: true })
    })
    await page.keyboard.press('Tab')
    await expect(input).toHaveValue('shared = 5\nshared')
    await expect(page.locator('.ledger-row').nth(1).locator('.caret-track')).toHaveText('shared')

    const seen = await page.evaluate(() => (window as unknown as { seen: CaretFrame[] }).seen)
    const afterInsert = seen.filter((frame) => frame.value === 'shared = 5\nshared')
    expect(afterInsert.length).toBeGreaterThan(0)
    // Once the text says `shared`, the caret is after it in every frame.
    expect(afterInsert.filter((frame) => frame.caret !== 'shared')).toEqual([])
  })
})

/**
 * Final QA pass (qa2, 2026-09-30): N1, N3, the prepend double space and the
 * boot flash. Each test reproduces the defect as QA reported it.
 */
test.describe('QA2 fixes (2026-09-30)', () => {
  const statusSave = (page: Page) => page.locator('footer.status-bar .status-save')

  test('N1: ⌘Z and ⇧⌘Z inside Settings leave the sheet behind it alone; the ledger still undoes after', async ({
    page,
  }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['# Bills', 'rent = $2,150'])
    await page.keyboard.press('Enter')
    await page.keyboard.type('insurance = $90')
    await expect(input).toHaveValue('# Bills\nrent = $2,150\ninsurance = $90')
    await expect(statusSave(page)).toHaveText('Saved on this device')

    await page.keyboard.press('ControlOrMeta+Comma')
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await expect(settings).toBeVisible()
    await settings.getByRole('group', { name: 'Theme', exact: true }).getByRole('button', { name: 'Light' }).click()
    await page.keyboard.press(`${MOD}+z`)
    await page.keyboard.press(`${MOD}+z`)
    await page.keyboard.press(`${MOD}+Shift+z`)
    await expect(settings).toBeVisible()
    await expect(input).toHaveValue('# Bills\nrent = $2,150\ninsurance = $90')

    await page.keyboard.press('Escape')
    await expect(settings).toHaveCount(0)
    await expect(input).toHaveValue('# Bills\nrent = $2,150\ninsurance = $90')
    // Back in the ledger, its history is intact: one ⌘Z takes the typing back.
    await expect(input).toBeFocused()
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).not.toHaveValue('# Bills\nrent = $2,150\ninsurance = $90')
  })

  test('N1: ⌘Z in the palette and with focus outside the ledger never edits the sheet', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['a = 4'])
    await page.keyboard.press('Enter')
    await page.keyboard.type('b = 5')
    await page.keyboard.press('ControlOrMeta+k')
    const palette = page.getByRole('dialog', { name: 'Command palette' })
    await expect(palette).toBeVisible()
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('a = 4\nb = 5')
    await page.keyboard.press('Escape')
    await expect(palette).toHaveCount(0)

    // Focus on a header button, no dialog open.
    await page.locator('header.sheet-header').getByRole('button', { name: 'Pin sheet' }).focus()
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue('a = 4\nb = 5')
  })

  test('N3: the scrub popup closes on Esc, on an outside press and on Close; focus and caret go back', async ({
    page,
  }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    const scrub = page.locator('.ledger-scrub')
    const caretAt = () => input.evaluate((el) => (el as HTMLTextAreaElement).selectionStart)
    await fillSheet(page, ['rate = 40', 'rate × 2'])
    const open = async () => {
      await input.click({ position: { x: 150, y: 14 }, modifiers: ['ControlOrMeta'] })
      await expect(scrub).toBeVisible()
    }

    // Esc straight after the ⌘-click (focus still in the ledger).
    await open()
    const before = await caretAt()
    await page.keyboard.press('Escape')
    await expect(scrub).toHaveCount(0)
    await expect(input).toBeFocused()
    expect(await caretAt()).toBe(before)

    // Esc from the slider.
    await open()
    await scrub.getByRole('slider', { name: 'Scrub number' }).focus()
    await page.keyboard.press('ArrowRight')
    await expect(input).toHaveValue('rate = 41\nrate × 2')
    await page.keyboard.press('Escape')
    await expect(scrub).toHaveCount(0)
    await expect(input).toBeFocused()
    expect(await caretAt()).toBe(before)

    // Close puts focus back in the ledger, not on <body>.
    await open()
    await scrub.getByRole('button', { name: 'CLOSE' }).click()
    await expect(scrub).toHaveCount(0)
    await expect(input).toBeFocused()
    expect(await caretAt()).toBe(before)

    // A press outside it closes it.
    await open()
    await page.locator('footer.status-bar').click()
    await expect(scrub).toHaveCount(0)
  })

  test('a space typed right after an operator prepend is swallowed: line1 × 12, not line1 ×  12', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['rent = $2,150'])
    await page.keyboard.press('Enter')
    await page.keyboard.type('* 12')
    await expect(input).toHaveValue('rent = $2,150\nline1 × 12')
    // Only the one space right after the prepend: a later space is typed as usual.
    await page.keyboard.press('Enter')
    await page.keyboard.type('+1 ')
    await expect(input).toHaveValue('rent = $2,150\nline1 × 12\nline2 + 1 ')
  })

  test('N4: a row using a line that has an error says so, in the ledger and in the summary', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['# Trip', 'price = 5 kg in EUR', 'line2 × 2'])
    await page.keyboard.press(DOC_START)
    const reason = "Line 2 has an error, so this can't use it"
    await expect(page.locator('.ledger-row').nth(2).locator('.value-error-text')).toHaveText(reason)
    await expect(page.getByRole('complementary', { name: 'Sheet summary' }).locator('.summary-issue-reason')).toHaveText([
      "Those units can't be converted",
      reason,
    ])
  })

  test('a reload never shows an empty Untitled sheet before the saved one', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['# Groceries', 'milk = $3'])
    await expect(statusSave(page)).toHaveText('Saved on this device')

    await page.addInitScript(() => {
      const seen: string[] = []
      ;(window as unknown as { __bootSeen: string[] }).__bootSeen = seen
      const check = () => {
        if (document.querySelector('.sheet-title')?.textContent === 'Untitled') seen.push('title Untitled')
        if (document.querySelector('.empty-state')) seen.push('examples')
        if (document.querySelector('.row-ghost')) seen.push('placeholder')
      }
      new MutationObserver(check).observe(document, { childList: true, subtree: true, characterData: true })
    })
    await page.reload()
    await expect(page.locator('.sheet-title')).toHaveText('Groceries')
    await expect(page.locator('.ledger-input')).toHaveValue('# Groceries\nmilk = $3')
    expect(await page.evaluate(() => (window as unknown as { __bootSeen: string[] }).__bootSeen)).toEqual([])
  })
})
