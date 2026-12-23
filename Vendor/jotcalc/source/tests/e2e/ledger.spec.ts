import { expect, test, newReturningContext } from './fixtures'
import type { Locator, Page } from '@playwright/test'

/**
 * Ledger e2e: geometry, the value column, the row states and the overlay
 * contract, against the built app.
 *
 * Each test gets a pristine browser context, so the app boots with its
 * auto-created empty sheet and the editor is empty.
 *
 * Every expected number below is written out by hand from the build plan
 * (docs/plans/FIRST_PASS_BUILD_PLAN.md section 2) and the handoff token table.
 * None is read back from the stylesheet or the components.
 */

const LINE_END = process.platform === 'darwin' ? 'Meta+ArrowRight' : 'End'
const LINE_START = process.platform === 'darwin' ? 'Meta+ArrowLeft' : 'Home'

/**
 * Where to click to put the caret in an empty sheet: on line 1. The middle of
 * the editor is not free on an empty sheet: the example list (N2) sits there,
 * above the textarea, and a click on it inserts an example.
 */
const LINE_ONE = { position: { x: 100, y: 14 } }

/** Type lines key by key, the way a person does, with Enter between them. */
async function typeLines(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) await page.keyboard.press('Enter')
    await page.keyboard.type(lines[i])
  }
}

type Extent = { left: number; right: number; rects: number }

/**
 * Horizontal extent of the TEXT painted inside an element: client rects of its
 * text nodes only, so padding, the lineN chip's box and the caret mirror do
 * not count. This is where the glyphs are, not where the boxes are.
 */
async function textExtent(locator: Locator): Promise<Extent> {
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

const box = (locator: Locator) =>
  locator.evaluate((el) => {
    const rect = el.getBoundingClientRect()
    return { left: rect.left, right: rect.right, top: rect.top, bottom: rect.bottom, width: rect.width, height: rect.height }
  })

/** The x of the insertion point the 2px caret is centred on. */
const caretX = async (caret: Locator) => {
  const rect = await box(caret)
  return (rect.left + rect.right) / 2
}

const css = (locator: Locator, property: string) =>
  locator.evaluate((el, prop) => getComputedStyle(el).getPropertyValue(prop), property)

test.describe('Ledger geometry', () => {
  test('renders rows on the 48px / 1fr / 158px / 72px grid, 28px tall, one value rule', async ({ page }) => {
    await page.goto('/')
    const row = page.locator('.ledger-row').first()
    await expect(row).toBeVisible()

    // Chrome resolves the `1fr` track to its used px width, so the computed
    // value is `48px <used>px 158px 72px`: fixed gutter, non-zero flexible
    // expression, fixed number and unit tracks.
    expect(await css(row, 'grid-template-columns')).toMatch(/^48px [1-9][\d.]*px 158px 72px$/)

    // Row rhythm: single-line rows are exactly 28px tall at the default size.
    expect(await css(row, 'height')).toBe('28px')

    // The row text and the textarea text start at the same x: gutter + pad.
    expect(await css(page.locator('.ledger-input'), 'padding-left')).toBe('58px')
    expect(await css(row.locator('.row-expression'), 'padding-left')).toBe('10px')
    expect(await css(row.locator('.row-number'), 'padding-right')).toBe('14px')

    // Exactly ONE value rule, 1px wide, on the value cell's left edge.
    await expect(page.locator('.value-rule')).toHaveCount(1)
    expect(await css(page.locator('.value-rule'), 'width')).toBe('1px')
    const rule = await box(page.locator('.value-rule'))
    const cell = await box(row.locator('.value-cell'))
    expect(cell.width).toBe(230)
    expect(Math.abs(rule.right - cell.left)).toBeLessThanOrEqual(0.5)
  })

  test('number right edges line up and units start on one column', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['48 in', '1500 km', '2*3'])
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(1).locator('.value-number')).toHaveText('1,500')
    await expect(rows.nth(2).locator('.value-number')).toHaveText('6')

    // The boundary between the number track and the unit track: 72px in from
    // the value cell's right edge.
    const cell = await box(rows.nth(0).locator('.value-cell'))
    expect(cell.width).toBe(230)
    const boundary = cell.right - 72

    const numbers = [
      await textExtent(rows.nth(0).locator('.value-number')),
      await textExtent(rows.nth(1).locator('.value-number')),
      await textExtent(rows.nth(2).locator('.value-number')),
    ]
    expect(numbers).toHaveLength(3)
    for (const number of numbers) {
      expect(number.rects).toBeGreaterThan(0)
      // Right-aligned: the last digit ends on the boundary, whatever the length.
      expect(Math.abs(number.right - boundary)).toBeLessThanOrEqual(0.5)
    }
    // Different lengths, so the left edges differ (guards against a test that
    // only ever compares identical strings).
    expect(numbers[1].left).toBeLessThan(numbers[0].left - 20)

    const units = [
      await textExtent(rows.nth(0).locator('.value-unit')),
      await textExtent(rows.nth(1).locator('.value-unit')),
    ]
    expect(units).toHaveLength(2)
    for (const unit of units) {
      expect(unit.rects).toBeGreaterThan(0)
      // Units start 8px after the boundary.
      expect(Math.abs(unit.left - (boundary + 8))).toBeLessThanOrEqual(0.5)
    }
    // A value without a unit leaves the unit track empty.
    await expect(rows.nth(2).locator('.value-unit')).toHaveCount(0)
  })

  test('at 1600px with the sidebar hidden the sheet column is 1040px and centred', async ({ page }) => {
    await page.setViewportSize({ width: 1600, height: 900 })
    await page.goto('/')
    await expect(page.locator('.ledger-row').first()).toBeVisible()
    // The whole window is the pane: the sidebar is hidden. (The summary
    // panel, the other thing that takes width, arrives in phase 5.)
    await page.getByRole('button', { name: 'Hide sidebar' }).click()
    await expect(page.locator('aside.sidebar')).toHaveCount(0)
    expect((await box(page.locator('.ledger'))).width).toBe(1600)

    const pane = await box(page.locator('.ledger'))
    const column = await box(page.locator('.ledger-column'))
    // The pane is wider than the cap, or this test proves nothing.
    expect(pane.width).toBeGreaterThan(1040 + 100)
    expect(column.width).toBe(1040)
    expect(Math.abs(column.left - pane.left - (pane.right - column.right))).toBeLessThanOrEqual(1)

    // The scroller is the column, not the pane.
    const scroll = await box(page.locator('.ledger-scroll'))
    expect(scroll.width).toBe(1040)

    // Below the cap the column simply fills the pane: 1100px less the
    // 268px sidebar, shown again.
    await page.setViewportSize({ width: 1100, height: 900 })
    await page.getByRole('button', { name: 'Show sidebar' }).click()
    await expect(page.locator('aside.sidebar')).toBeVisible()
    const narrowPane = await box(page.locator('.ledger'))
    const narrowColumn = await box(page.locator('.ledger-column'))
    expect(narrowPane.width).toBeLessThan(1040)
    expect(narrowColumn.width).toBe(narrowPane.width)
  })

  test('the value rule sits on the value cells left edge, also when the sheet scrolls', async ({ page }) => {
    await page.goto('/')
    // Tall enough to scroll vertically: 45 rows of 28px in a 720px window.
    const lines = Array.from({ length: 45 }, (_, i) => `${i + 1} * 2`)
    await page.locator('.ledger-input').click(LINE_ONE)
    await page.keyboard.insertText(lines.join('\n'))
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(45)

    const scroll = page.locator('.ledger-scroll')
    const metrics = await scroll.evaluate((el) => ({
      scrollbar: (el as HTMLElement).offsetWidth - el.clientWidth,
      overflows: el.scrollHeight > el.clientHeight,
    }))
    expect(metrics.overflows).toBe(true)
    // The stylesheet's scrollbars are 8px wide and take layout space.
    expect(metrics.scrollbar).toBe(8)
    expect(await css(page.locator('.ledger'), '--lg-sbw')).toBe('8px')

    const rule = await box(page.locator('.value-rule'))
    const cell = await box(rows.nth(20).locator('.value-cell'))
    expect(Math.abs(rule.right - cell.left)).toBeLessThanOrEqual(0.5)

    // The rule runs the full height of the pane, through its top padding.
    const pane = await box(page.locator('.ledger'))
    expect(rule.top).toBe(pane.top)
    expect(rule.bottom).toBe(pane.bottom)
  })

  test('the ledger follows the caret wherever it moves; refocusing does not scroll', async ({ page }) => {
    await page.goto('/')
    const lines = Array.from({ length: 45 }, (_, i) => `${i + 1} * 2`)
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.insertText(lines.join('\n'))
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(45)

    const scroll = page.locator('.ledger-scroll')
    const scrollTop = () => scroll.evaluate((el) => el.scrollTop)
    /** The caret is on `row` and entirely inside the scrollport. */
    const caretInView = async (row: number) => {
      const caret = rows.nth(row).locator('.ledger-caret')
      await expect(caret).toHaveCount(1)
      await expect
        .poll(async () => {
          const port = await box(scroll)
          const rect = await box(caret)
          return rect.top >= port.top && rect.bottom <= port.bottom
        })
        .toBe(true)
    }
    /**
     * Move the caret the way code does (a jump to a line, an insert from a
     * menu): set the selection, then let the ledger read it back (its keyup
     * handler), with no keystroke for the browser to scroll to.
     */
    const moveCaretTo = (offset: 'start' | 'end') =>
      input.evaluate((el, where) => {
        const area = el as HTMLTextAreaElement
        const position = where === 'start' ? 0 : area.value.length
        area.setSelectionRange(position, position)
        area.dispatchEvent(new KeyboardEvent('keyup', { bubbles: true }))
      }, offset)

    // Typed to the bottom: the caret is on the last line and in view.
    await caretInView(44)
    expect(await scrollTop()).toBeGreaterThan(400)

    // The caret jumps to line 1 without a keystroke: the ledger scrolls back.
    await moveCaretTo('start')
    await expect(rows.nth(0)).toHaveClass(/current/)
    await expect.poll(scrollTop).toBe(0)
    await caretInView(0)

    // And to the last line again.
    await moveCaretTo('end')
    await expect(rows.nth(44)).toHaveClass(/current/)
    await expect.poll(scrollTop).toBeGreaterThan(400)
    await caretInView(44)

    // The reader scrolls back to the top, then focus leaves and comes back
    // (another window, a dialog). The caret did not move, so the sheet stays
    // where it was left.
    await scroll.evaluate((el) => {
      el.scrollTop = 0
    })
    await input.evaluate((el) => (el as HTMLTextAreaElement).blur())
    await expect(page.locator('.ledger-caret')).toHaveCount(0)
    await input.evaluate((el) => (el as HTMLTextAreaElement).focus({ preventScroll: true }))
    await expect(input).toBeFocused()
    await expect(rows.nth(44).locator('.ledger-caret')).toHaveCount(1)
    expect(await scrollTop()).toBe(0)
  })

  test('a long line scrolls horizontally and the value cell stays pinned', async ({ page }) => {
    await page.goto('/')
    const long = Array.from({ length: 60 }, (_, i) => String(i + 1)).join(' + ')
    await typeLines(page, ['2 + 3', long])
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(2)
    await expect(rows.nth(1).locator('.value-number')).toHaveText('1,830')

    const scroll = page.locator('.ledger-scroll')
    const read = () =>
      scroll.evaluate((el) => ({
        scrollWidth: el.scrollWidth,
        clientWidth: el.clientWidth,
        scrollLeft: el.scrollLeft,
        portRight: el.getBoundingClientRect().left + el.clientLeft + el.clientWidth,
        portLeft: el.getBoundingClientRect().left + el.clientLeft,
      }))

    // The line is wider than the pane, so the canvas grew and can scroll…
    const typed = await read()
    expect(typed.scrollWidth).toBeGreaterThan(typed.clientWidth + 200)
    // …and typing to its end scrolled the ledger along with the caret.
    expect(typed.scrollLeft).toBeGreaterThan(200)

    const pinned = async () => {
      const port = await read()
      const cells = [await box(rows.nth(0).locator('.value-cell')), await box(rows.nth(1).locator('.value-cell'))]
      for (const cell of cells) {
        expect(cell.width).toBe(230)
        expect(Math.abs(cell.right - port.portRight)).toBeLessThanOrEqual(0.5)
      }
      const gutter = await box(rows.nth(1).locator('.row-number'))
      expect(Math.abs(gutter.left - port.portLeft)).toBeLessThanOrEqual(0.5)
      const rule = await box(page.locator('.value-rule'))
      expect(Math.abs(rule.right - cells[0].left)).toBeLessThanOrEqual(0.5)
    }
    await pinned()

    // The end of the line, and the caret after it, are in the part of the
    // scrollport the sticky value cells do not cover.
    const valueLeft = (await box(rows.nth(1).locator('.value-cell'))).left
    const caret = rows.nth(1).locator('.ledger-caret')
    await expect(caret).toHaveCount(1)
    expect((await textExtent(rows.nth(1).locator('.row-expression'))).right).toBeLessThan(valueLeft)
    expect((await box(caret)).right).toBeLessThan(valueLeft)

    // Back to the start of the line: the ledger scrolls back, and the caret
    // comes out from under the sticky gutter.
    await page.keyboard.press(LINE_START)
    await expect.poll(async () => (await read()).scrollLeft).toBe(0)
    expect((await box(caret)).left).toBeGreaterThanOrEqual((await box(rows.nth(1).locator('.row-number'))).right)
    await pinned()

    // The overlay itself never scrolls: it is as wide as the text it holds.
    expect(await page.locator('.ledger-input').evaluate((el) => el.scrollLeft)).toBe(0)
  })
})

test.describe('Ledger overlay', () => {
  const FONTS = [
    { id: 'mono', family: /^"IBM Plex Mono"/, proportional: false },
    { id: 'serif', family: /^ui-serif/, proportional: true },
    { id: 'sans', family: /^"IBM Plex Sans"/, proportional: true },
    { id: 'system', family: /^system-ui/, proportional: true },
  ]

  test('caret and rendered glyphs agree with the textarea in all four typefaces', async ({ browser }) => {
    expect(FONTS).toHaveLength(4)
    // What is typed, and what the pipeline makes of it.
    const typed = ['## Rent and bills', 'rent = $2150', 'line2 * 12 + 40', 'total = (rent + Tax) * 2']
    const stored = ['## Rent and bills', 'rent = $2,150', 'line2 × 12 + 40', 'total = (rent + Tax) × 2']

    for (const font of FONTS) {
      const context = await newReturningContext(browser)
      await context.addInitScript((id) => {
        localStorage.setItem('jotcalc-editor-prefs', JSON.stringify({ state: { font: id, size: 15 }, version: 0 }))
      }, font.id)
      const page = await context.newPage()
      await page.goto('/')
      await expect(page.locator('html')).toHaveAttribute('data-editor-font', font.id)

      const input = page.locator('.ledger-input')
      await typeLines(page, typed)
      await expect(input).toHaveValue(stored.join('\n'))
      const rows = page.locator('.ledger-row')
      await expect(rows).toHaveCount(4)
      await page.evaluate(() => document.fonts.ready)

      // The typeface really is the one under test, and really is (or is not)
      // proportional: four passes in the same face would prove nothing.
      expect(await css(input, 'font-family'), font.id).toMatch(font.family)

      /**
       * Where the textarea draws `text`: a probe span in the textarea's own
       * computed font, starting at the textarea's text origin.
       */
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
          return { left: rect.left, right: rect.right, width: rect.width }
        }, text)

      const narrow = await probe('iiiiiiii')
      const wide = await probe('MMMMMMMM')
      expect(wide.width - narrow.width > 1, `${font.id} proportional`).toBe(font.proportional)

      const rowHeight = 28
      for (let i = 0; i < stored.length; i += 1) {
        const label = `${font.id} line ${i + 1}`
        const want = await probe(stored[i])
        const painted = await textExtent(rows.nth(i).locator('.row-expression'))
        expect(painted.rects, label).toBeGreaterThan(0)
        expect(Math.abs(painted.left - want.left), `${label}: text start`).toBeLessThanOrEqual(0.5)
        expect(Math.abs(painted.right - want.right), `${label}: text end`).toBeLessThanOrEqual(0.5)

        // Put the caret on this line with a real click, then at its end.
        await input.click({ position: { x: 120, y: rowHeight * i + rowHeight / 2 } })
        await page.keyboard.press(LINE_END)
        await expect(rows.nth(i)).toHaveClass(/current/)
        const caret = rows.nth(i).locator('.ledger-caret')
        await expect(caret).toHaveCount(1)
        expect(Math.abs((await caretX(caret)) - want.right), `${label}: caret at end`).toBeLessThanOrEqual(0.5)

        // And in the middle of the line: five characters in.
        await page.keyboard.press(LINE_START)
        for (let step = 0; step < 5; step += 1) await page.keyboard.press('ArrowRight')
        const prefix = await probe(stored[i].slice(0, 5))
        expect(Math.abs((await caretX(caret)) - prefix.right), `${label}: caret at column 5`).toBeLessThanOrEqual(0.5)
      }
      await context.close()
    }
  })

  test('typing `2 + 3` shows value 5 in the value column', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)
    await page.keyboard.type('2 + 3')

    await expect(page.locator('.value-cell .ink').first()).toHaveText('5')
  })

  test('a // note can be typed key by key, on the first line and below a result', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await typeLines(page, ['// two more quotes'])
    await expect(input).toHaveValue('// two more quotes')
    const rows = page.locator('.ledger-row')
    await expect(rows.nth(0).locator('.tok-comment')).toHaveText('// two more quotes')

    // Below a result the first `/` is the operator-prepend (`line2 ÷ `); the
    // second one still has to make it a note.
    await page.keyboard.press('Enter')
    await page.keyboard.type('2+3')
    await expect(rows.nth(1).locator('.value-number')).toHaveText('5')
    await page.keyboard.press('Enter')
    await page.keyboard.type('/')
    await expect(input).toHaveValue('// two more quotes\n2 + 3\nline2 ÷ ')
    await page.keyboard.type('/ before booking')
    await expect(input).toHaveValue('// two more quotes\n2 + 3\n// before booking')
    await expect(rows).toHaveCount(3)
    await expect(rows.nth(2).locator('.tok-comment')).toHaveText('// before booking')
    // The next character goes to the end of the note, so the caret followed.
    await page.keyboard.type('!')
    await expect(input).toHaveValue('// two more quotes\n2 + 3\n// before booking!')
    await expect(page.locator('.value-error')).toHaveCount(0)
  })

  test('a year in a date is typed without a thousands separator', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await typeLines(page, ['start = Oct 12 2026', 'budget = 2026'])
    // The date keeps its year; a bare four-digit number is still grouped.
    await expect(input).toHaveValue('start = Oct 12 2026\nbudget = 2,026')
  })
})

test.describe('Ledger rows', () => {
  test('current row has the tint, the 2px marker and an accent line number', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await typeLines(page, ['2 + 3', '4 + 4'])
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(2)
    await expect(rows.nth(1)).toHaveClass(/current/)
    await expect(rows.nth(0)).not.toHaveClass(/current/)

    // Dark tokens from the handoff table: tint rgba(180,190,254,0.07), accent
    // and accent text #B4BEFE, line numbers #7F849C.
    expect(await css(rows.nth(1), 'background-color')).toBe('rgba(180, 190, 254, 0.07)')
    // The marker is on the sticky gutter cell, where it cannot be covered.
    expect(await css(rows.nth(1).locator('.row-number'), 'box-shadow')).toBe('rgb(180, 190, 254) 2px 0px 0px 0px inset')
    expect(await css(rows.nth(1).locator('.row-number-handle'), 'color')).toBe('rgb(180, 190, 254)')
    // The sticky cells stay opaque under the translucent tint.
    expect(await css(rows.nth(1).locator('.row-number'), 'background-image')).toContain('linear-gradient')
    expect(await css(rows.nth(1).locator('.value-cell'), 'background-image')).toContain('linear-gradient')

    // The other row has none of it.
    expect(await css(rows.nth(0), 'background-color')).toBe('rgba(0, 0, 0, 0)')
    expect(await css(rows.nth(0).locator('.row-number'), 'box-shadow')).toBe('none')
    expect(await css(rows.nth(0).locator('.row-number-handle'), 'color')).toBe('rgb(127, 132, 156)')

    // The caret is the accent, 2px wide and 18px tall in a 28px row.
    const caret = rows.nth(1).locator('.ledger-caret')
    expect(await css(caret, 'background-color')).toBe('rgb(180, 190, 254)')
    const caretBox = await box(caret)
    expect(caretBox.width).toBe(2)
    expect(caretBox.height).toBe(18)
    const rowBox = await box(rows.nth(1))
    expect(caretBox.top).toBeGreaterThanOrEqual(rowBox.top)
    expect(caretBox.bottom).toBeLessThanOrEqual(rowBox.bottom)
    expect(await css(page.locator('.ledger-input'), 'caret-color')).toBe('rgba(0, 0, 0, 0)')
  })

  test('an undefined name shows a wavy underline and "x is not defined"; while still typing it shows …', async ({
    page,
  }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    const rows = page.locator('.ledger-row')

    // Still typing the name: the caret is touching it, so nothing is wrong yet.
    await typeLines(page, ['total = rent'])
    await expect(rows.nth(0).locator('.value-pending')).toHaveText('…')
    await expect(rows.nth(0).locator('.value-error')).toHaveCount(0)
    await expect(rows.nth(0).locator('.tok-error')).toHaveCount(0)
    await expect(rows.nth(0)).not.toHaveClass(/error/)
    // The … is right-aligned in the number track and muted (#A6ADC8).
    const cell = await box(rows.nth(0).locator('.value-cell'))
    const dots = await textExtent(rows.nth(0).locator('.value-pending'))
    expect(Math.abs(dots.right - (cell.right - 72))).toBeLessThanOrEqual(0.5)
    expect(await css(rows.nth(0).locator('.value-pending'), 'color')).toBe('rgb(166, 173, 200)')

    // The line is finished and the name is still unknown, but the caret is on it: still …
    await page.keyboard.type(' + 1')
    await expect(page.locator('.ledger-input')).toHaveValue('total = rent + 1')
    await expect(rows.nth(0).locator('.value-pending')).toHaveText('…')
    await expect(rows.nth(0).locator('.value-error')).toHaveCount(0)
    await expect(rows.nth(0).locator('.tok-error')).toHaveCount(0)

    // Once the caret leaves the line it is an error.
    await page.keyboard.press('Enter')
    await expect(rows).toHaveCount(2)
    await expect(rows.nth(0).locator('.value-error-text')).toHaveText('rent is not defined')
    await expect(rows.nth(0).locator('.value-error svg')).toHaveCount(1)
    await expect(rows.nth(0).locator('.value-cell')).toHaveAttribute(
      'title',
      'rent is not defined. Give it a value on an earlier line, or replace it with a number.',
    )
    // Error colour #F38BA8, in the UI sans face at 13px.
    expect(await css(rows.nth(0).locator('.value-error'), 'color')).toBe('rgb(243, 139, 168)')
    expect(await css(rows.nth(0).locator('.value-error'), 'font-size')).toBe('13px')
    expect(await css(rows.nth(0).locator('.value-error'), 'font-family')).toMatch(/^"IBM Plex Sans"/)

    // Exactly the offending word is underlined, wavy, in the error colour.
    const marked = rows.nth(0).locator('.tok-error')
    await expect(marked).toHaveCount(1)
    await expect(marked).toHaveText('rent')
    expect(await css(marked, 'text-decoration-line')).toBe('underline')
    expect(await css(marked, 'text-decoration-style')).toBe('wavy')
    expect(await css(marked, 'text-decoration-color')).toBe('rgb(243, 139, 168)')
    expect(await css(marked, 'color')).toBe('rgb(243, 139, 168)')

    // Its number turns error-coloured too.
    await expect(rows.nth(0)).toHaveClass(/error/)
    expect(await css(rows.nth(0).locator('.row-number-handle'), 'color')).toBe('rgb(243, 139, 168)')
    await expect(rows.nth(0).locator('.value-error-text')).toHaveText('rent is not defined')
  })

  test('a ## heading row shows its section total with the unit; mixed units read "mixed"', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await typeLines(page, ['# Kitchen', '## Materials', 'tile = $1.2k', 'cabinets = 14*$385'])
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(4)

    // 1,200 + 5,390 USD. The engine's own subtotal is not what is shown.
    const heading = rows.nth(1)
    await expect(heading.locator('.value-section')).toHaveText('6,590.00')
    await expect(heading.locator('.value-unit')).toHaveText('USD')
    // Section colour #74C7EC at weight 600; the unit is muted #A6ADC8.
    expect(await css(heading.locator('.value-section'), 'color')).toBe('rgb(116, 199, 236)')
    expect(await css(heading.locator('.value-section'), 'font-weight')).toBe('600')
    expect(await css(heading.locator('.value-unit'), 'color')).toBe('rgb(166, 173, 200)')
    // The `#` title row shows nothing at all (it used to show a dash).
    await expect(rows.nth(0).locator('.value-cell')).toHaveText('')

    // A second unit in the section: there is no single total any more.
    await page.keyboard.press('Enter')
    await page.keyboard.type('48 in')
    await expect(rows).toHaveCount(5)
    await expect(heading.locator('.value-number')).toHaveText('mixed')
    await expect(heading.locator('.value-section')).toHaveCount(0)
  })

  test('clicking a value copies it and shows Copied', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['1234 + 4321', '48 in'])
    const rows = page.locator('.ledger-row')
    await expect(rows.nth(0).locator('.value-number')).toHaveText('5,555')
    await expect(rows.nth(1).locator('.value-unit')).toHaveText('in')

    // The old hover COPY tag is gone.
    await expect(page.locator('.copy-tag')).toHaveCount(0)

    const cell = rows.nth(0).locator('.value-cell')
    await cell.click()
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('5,555')
    await expect(cell).toHaveClass(/copied/)
    await expect(cell.locator('.value-unit')).toHaveText('Copied')
    // The number stays readable during the flash.
    await expect(cell.locator('.value-number')).toHaveText('5,555')
    // The click did not take the focus out of the editor.
    await expect(page.locator('.ledger-input')).toBeFocused()

    // A value with a unit copies both, and gets its unit back after the flash.
    const unitCell = rows.nth(1).locator('.value-cell')
    await unitCell.click()
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('48 in')
    await expect(unitCell.locator('.value-unit')).toHaveText('Copied')
    await expect(unitCell.locator('.value-unit')).toHaveText('in', { timeout: 3000 })
    await expect(unitCell).not.toHaveClass(/copied/)
  })

  test('⌘⇧C copies the caret line’s value from the keyboard, with the same Copied flash', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['1234 + 4321', '48 in'])
    const rows = page.locator('.ledger-row')
    await expect(rows.nth(1).locator('.value-unit')).toHaveText('in')

    const text = await page.locator('.ledger-input').inputValue()
    // The caret is on line 2.
    await page.keyboard.press('ControlOrMeta+Shift+KeyC')
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('48 in')
    await expect(rows.nth(1).locator('.value-cell')).toHaveClass(/copied/)
    await expect(rows.nth(1).locator('.value-unit')).toHaveText('Copied')
    await expect(rows.nth(0).locator('.value-cell')).not.toHaveClass(/copied/)
    await expect(page.locator('.ledger-input')).toBeFocused()
    // The text was not touched.
    await expect(page.locator('.ledger-input')).toHaveValue(text)

    await page.keyboard.press('ArrowUp')
    await page.keyboard.press('ControlOrMeta+Shift+KeyC')
    expect(await page.evaluate(() => navigator.clipboard.readText())).toBe('5,555')
    await expect(rows.nth(0).locator('.value-unit')).toHaveText('Copied')

    // It is a registry command: in the palette under its name, with its keys.
    await page.keyboard.press('ControlOrMeta+k')
    const palette = page.getByRole('dialog')
    await page.keyboard.type('copy')
    const option = palette.getByRole('option', { name: /Copy this line’s value|Copy this line's value/ })
    await expect(option).toHaveCount(1)
  })
})

test.describe('Ledger behaviours kept from before the redesign (L8)', () => {
  test('the first # line names the sheet; removing it returns the name to Untitled', async ({ page }) => {
    await page.goto('/')
    const name = page.locator('.sheet-row.active .sheet-row-name')
    await expect(name).toHaveText('Untitled')

    await typeLines(page, ['# Trip budget', '2 + 3'])
    await expect(name).toHaveText('Trip budget')

    // Select All leaves the name line out, so clearing the sheet keeps the name.
    await page.keyboard.press('ControlOrMeta+a')
    await page.keyboard.press('Backspace')
    await expect(page.locator('.ledger-input')).toHaveValue('# Trip budget\n')
    await expect(name).toHaveText('Trip budget')

    // Removing the # line itself un-names the sheet.
    await page.keyboard.press('ArrowUp')
    await page.keyboard.press('End')
    await page.keyboard.press('Shift+Home')
    await page.keyboard.press('Backspace')
    await page.keyboard.press('Delete')
    await expect(page.locator('.ledger-input')).toHaveValue('')
    await expect(name).toHaveText('Untitled')
  })

  test('dragging a gutter number reorders the lines', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['alpha = 1', 'beta = 2', 'gamma = 3'])
    const input = page.locator('.ledger-input')
    await expect(input).toHaveValue('alpha = 1\nbeta = 2\ngamma = 3')

    const handles = page.locator('.row-number-handle')
    await expect(handles).toHaveCount(3)
    await handles.nth(2).dragTo(page.locator('.row-number').nth(0))
    await expect(input).toHaveValue('gamma = 3\nalpha = 1\nbeta = 2')
    await expect(page.locator('.ledger-row').nth(0).locator('.value-number')).toHaveText('3')
  })

  test('ctrl/cmd-click on a line opens the number scrub and scrubbing rewrites the number', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['rate = 40', 'rate * 2'])
    const input = page.locator('.ledger-input')
    const rows = page.locator('.ledger-row')
    await expect(rows.nth(1).locator('.value-number')).toHaveText('80')

    await expect(page.locator('.ledger-scrub')).toHaveCount(0)
    await input.click({ position: { x: 100, y: 14 }, modifiers: ['ControlOrMeta'] })
    const scrub = page.locator('.ledger-scrub')
    await expect(scrub).toBeVisible()
    await expect(scrub.locator('.ledger-popup-label')).toHaveText('SCRUB LINE 1')
    await expect(scrub.locator('.ledger-scrub-value')).toHaveText('40')

    await scrub.getByRole('slider', { name: 'Scrub number' }).fill('55')
    await expect(input).toHaveValue('rate = 55\nrate × 2')
    await expect(rows.nth(1).locator('.value-number')).toHaveText('110')

    await scrub.getByRole('button', { name: 'CLOSE' }).click()
    await expect(page.locator('.ledger-scrub')).toHaveCount(0)
  })
})
