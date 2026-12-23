import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

const LINE_ONE = { position: { x: 100, y: 14 } }

async function fillSheet(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  await page.keyboard.insertText(lines.join('\n'))
  await expect(page.locator('.ledger-row')).toHaveCount(lines.length)
}

/** Option-drag from the first line down to the last, at the start of the text. */
async function optionDrag(page: Page, lineCount: number) {
  const box = (await page.locator('.ledger-input').boundingBox())!
  const rowHeight = (await page.locator('.ledger-row').first().boundingBox())!.height
  // Left of the first character: column 0 on every line.
  const padding = await page.locator('.ledger-input').evaluate((el) => parseFloat(getComputedStyle(el).paddingLeft))
  const x = box.x + padding - 2
  await page.mouse.move(x, box.y + rowHeight / 2)
  await page.keyboard.down('Alt')
  await page.mouse.down()
  await page.mouse.move(x, box.y + rowHeight * (lineCount - 0.5), { steps: 6 })
  await page.mouse.up()
  await page.keyboard.up('Alt')
}

test.describe('Column edit (Option/Alt-drag)', () => {
  test('Option-drag across four lines, then 8% becomes 9% on all of them', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    const rows = ['100 + 8%', '200 + 8%', '300 + 8%', '400 + 8%']
    await fillSheet(page, rows)
    const values = page.locator('.value-cell .ink')
    await expect(values.nth(0)).toHaveText('108')
    await expect(values.nth(3)).toHaveText('432')

    await optionDrag(page, 4)
    await expect(page.locator('.ledger-caret')).toHaveCount(4)

    // Step over `100 + 8` (the same on every line) with one key each, then edit.
    for (let i = 0; i < 7; i += 1) await page.keyboard.press('ArrowRight')
    await page.keyboard.press('Backspace')
    await page.keyboard.type('9')
    await expect(input).toHaveValue('100 + 9%\n200 + 9%\n300 + 9%\n400 + 9%')
    await expect(values.nth(0)).toHaveText('109')
    await expect(values.nth(1)).toHaveText('218')
    await expect(values.nth(2)).toHaveText('327')
    await expect(values.nth(3)).toHaveText('436')

    // One undo takes back the whole burst (backspace and the typed digit).
    const MOD = process.platform === 'darwin' ? 'Meta' : 'Control'
    await page.keyboard.press(`${MOD}+z`)
    await expect(input).toHaveValue(rows.join('\n'))
  })

  test('Alt+Shift+Up adds cursors, typing hits all, Escape collapses to one', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['1', '2', '3'])
    await page.keyboard.press('Alt+Shift+ArrowUp')
    await page.keyboard.press('Alt+Shift+ArrowUp')
    await expect(page.locator('.ledger-caret')).toHaveCount(3)
    await page.keyboard.type('0')
    await expect(input).toHaveValue('10\n20\n30')

    await page.keyboard.press('Escape')
    await expect(page.locator('.ledger-caret')).toHaveCount(1)
    await page.keyboard.type('5')
    await expect(input).toHaveValue('10\n20\n305')
  })

  test('Option-click adds a cursor on each clicked line', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['1', '2', '3'])
    const box = (await input.boundingBox())!
    const rowHeight = (await page.locator('.ledger-row').first().boundingBox())!.height
    // Past the end of the text: the cursor lands at each line's end.
    const x = box.x + 160
    await page.keyboard.down('Alt')
    await page.mouse.click(x, box.y + rowHeight * 0.5)
    await page.mouse.click(x, box.y + rowHeight * 1.5)
    await page.keyboard.up('Alt')
    await expect(page.locator('.ledger-caret')).toHaveCount(3)
    await page.keyboard.type('0')
    await expect(input).toHaveValue('10\n20\n30')
  })

  test('Option pressed after the drag has started still gives a cursor per line', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await fillSheet(page, ['1', '2', '3'])
    const box = (await input.boundingBox())!
    const rowHeight = (await page.locator('.ledger-row').first().boundingBox())!.height
    const padding = await input.evaluate((el) => parseFloat(getComputedStyle(el).paddingLeft))
    const x = box.x + padding - 2
    await page.mouse.move(x, box.y + rowHeight / 2)
    await page.mouse.down()
    await page.keyboard.down('Alt')
    await page.mouse.move(x, box.y + rowHeight * 2.5, { steps: 6 })
    await page.mouse.up()
    await page.keyboard.up('Alt')
    await expect(page.locator('.ledger-caret')).toHaveCount(3)
    await page.keyboard.type('0')
    await expect(input).toHaveValue('01\n02\n03')
  })
})
