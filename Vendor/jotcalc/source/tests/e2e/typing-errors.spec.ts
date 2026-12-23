import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * The line being typed on never shows an error: no message in the value
 * column, no underline on its words, no entry in the Issues list. The error
 * shows as soon as the caret leaves it. Other lines are unaffected.
 */

const LINE_ONE = { position: { x: 100, y: 14 } }
const DOC_START = process.platform === 'darwin' ? 'Meta+ArrowUp' : 'Control+Home'

async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

const row = (page: Page, index: number) => page.locator('.ledger-row').nth(index)
const panel = (page: Page) => page.getByRole('complementary', { name: 'Sheet summary' })
const issuesHeading = (page: Page) => panel(page).getByRole('heading', { name: /^Issues/ })

test.describe('Errors on the line being typed', () => {
  test('typing an incomplete line shows no error, underline or issue; moving off it shows them', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['rent = $1,200', 'rent + 5 5'])
    // The caret is at the end of line 2, which cannot be read: nothing is flagged
    await expect(row(page, 1).locator('.value-error')).toHaveCount(0)
    await expect(row(page, 1).locator('.tok-error')).toHaveCount(0)
    await expect(row(page, 1).locator('.value-pending')).toHaveText('…')
    await expect(panel(page).locator('.summary-issue')).toHaveCount(0)
    await expect(issuesHeading(page)).toHaveCount(0)

    // Typing on it keeps it quiet
    await page.keyboard.type(' +')
    await expect(row(page, 1).locator('.value-error')).toHaveCount(0)
    await expect(panel(page).locator('.summary-issue')).toHaveCount(0)

    // Caret up to line 1: line 2 now reports its error
    await page.keyboard.press('ArrowUp')
    await expect(row(page, 1).locator('.value-error-text')).toHaveText("JotCalc can't read this line")
    await expect(row(page, 1).locator('.tok-error').first()).toBeVisible()
    await expect(issuesHeading(page)).toHaveText('Issues · 1')

    // And back down: quiet again
    await page.keyboard.press('ArrowDown')
    await expect(row(page, 1).locator('.value-error')).toHaveCount(0)
    await expect(panel(page).locator('.summary-issue')).toHaveCount(0)
  })

  test('a bad line elsewhere still shows while typing on another; a click or blur shows the line left', async ({
    page,
  }) => {
    await page.goto('/')
    await fillSheet(page, ['2 +', 'rent = 5 5', '10 + 1'])
    await page.keyboard.press(DOC_START)
    await page.keyboard.press('ArrowDown')
    await page.keyboard.press('ArrowDown')
    // Caret on line 3 (fine). Lines 1 and 2 are not under the caret: both show
    await expect(row(page, 0).locator('.value-error-text')).toHaveText("JotCalc can't read this line")
    await expect(row(page, 1).locator('.value-error-text')).toHaveText("JotCalc can't read this line")
    await expect(issuesHeading(page)).toHaveText('Issues · 2')

    // Type on line 3 and make it bad: line 3 stays quiet, lines 1 and 2 still show
    await page.keyboard.press('End')
    await page.keyboard.type(' (')
    await expect(row(page, 2).locator('.value-error')).toHaveCount(0)
    await expect(row(page, 0).locator('.value-error-text')).toBeVisible()
    await expect(row(page, 1).locator('.value-error-text')).toBeVisible()
    await expect(issuesHeading(page)).toHaveText('Issues · 2')

    // A click on line 2 moves the caret there: line 2 goes quiet, line 3 shows
    const rowHeight = (await row(page, 0).boundingBox())!.height
    await page.locator('.ledger-input').click({ position: { x: 120, y: rowHeight * 1.5 } })
    await expect(row(page, 1).locator('.value-error')).toHaveCount(0)
    await expect(row(page, 2).locator('.value-error-text')).toBeVisible()
    await expect(issuesHeading(page)).toHaveText('Issues · 2')

    // Leaving the editor shows the line the caret was on
    await page.locator('.ledger-input').blur()
    await expect(row(page, 1).locator('.value-error-text')).toBeVisible()
    await expect(issuesHeading(page)).toHaveText('Issues · 3')
  })

  test('a selection that spans lines does not hide the line it starts on', async ({ page }) => {
    await page.goto('/')
    await fillSheet(page, ['5 5', '1 + 1'])
    await page.keyboard.press(DOC_START)
    await expect(row(page, 0).locator('.value-error')).toHaveCount(0)
    await page.keyboard.press('Shift+ArrowDown')
    await expect(row(page, 0).locator('.value-error-text')).toBeVisible()
  })
})
