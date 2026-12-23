import { expect, sheetFile, test } from './fixtures'
import type { Download, Page } from '@playwright/test'

/**
 * Shell e2e (phase 4): sidebar, sheet header, menus, import and export, the
 * empty sheet's examples, and the registry-driven keyboard layer, against the
 * build the built app.
 *
 * Each test starts from empty storage: the app boots with one empty sheet.
 * Sheets are made the way a person makes them (New sheet, then typing), and
 * every expected value is written out by hand.
 */

/** A click on line 1: on an empty sheet the example list covers the middle of the editor. */
const LINE_ONE = { position: { x: 100, y: 14 } }
const DOC_END = process.platform === 'darwin' ? 'Meta+ArrowDown' : 'Control+End'

type StoredSheet = { id: string; name: string; content: string; updatedAt: number; favorite?: boolean }

/** Every row of the sheets table, read straight from IndexedDB. */
function storedSheets(page: Page): Promise<StoredSheet[]> {
  return page.evaluate(
    () =>
      new Promise<StoredSheet[]>((resolve, reject) => {
        const request = indexedDB.open('jotcalc-db')
        request.onerror = () => reject(request.error)
        request.onsuccess = () => {
          const database = request.result
          const all = database.transaction('sheets').objectStore('sheets').getAll()
          all.onsuccess = () => {
            database.close()
            resolve(all.result as StoredSheet[])
          }
          all.onerror = () => reject(all.error)
        }
      }),
  )
}

/** Type lines key by key into the open sheet, with Enter between them. */
async function typeLines(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) await page.keyboard.press('Enter')
    await page.keyboard.type(lines[i])
  }
}

/** New sheet from the sidebar button, then type into it. */
async function newSheet(page: Page, lines: string[]) {
  const before = await page.locator('.sheet-row').count()
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(page.locator('.sheet-row')).toHaveCount(before + 1)
  await expect(page.locator('.ledger-input')).toHaveValue('')
  await typeLines(page, lines)
}

/** Wait until storage holds `content` for the sheet whose first line is `# title`. */
async function waitForSaved(page: Page, title: string, content: string) {
  await expect
    .poll(async () => (await storedSheets(page)).find((sheet) => sheet.content.startsWith(`# ${title}`))?.content)
    .toBe(content)
}

const sidebar = (page: Page) => page.locator('aside.sidebar')
const header = (page: Page) => page.locator('header.sheet-header')
const title = (page: Page) => header(page).getByRole('heading', { level: 1 })
const group = (page: Page, label: 'Pinned' | 'Recent') =>
  sidebar(page).locator('section.sidebar-group', { has: page.getByRole('heading', { name: new RegExp(`^${label}`) }) })
const groupNames = (page: Page, label: 'Pinned' | 'Recent') => group(page, label).locator('.sheet-row-name')
const groupCount = (page: Page, label: 'Pinned' | 'Recent') => group(page, label).locator('.sidebar-group-count')

async function readDownload(download: Download): Promise<string> {
  const stream = await download.createReadStream()
  const chunks: Buffer[] = []
  for await (const chunk of stream) chunks.push(Buffer.from(chunk))
  return Buffer.concat(chunks).toString('utf8')
}

const focusedText = (page: Page) => page.evaluate(() => document.activeElement?.textContent ?? '')

test.describe('Sidebar', () => {
  test('pinning moves a sheet to Pinned and the counts update', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Groceries', 'milk = $3'])
    await newSheet(page, ['# Rent', 'rent = $2150'])
    await newSheet(page, ['# Trip', 'nights = 6'])

    // Nothing pinned yet: no Pinned group at all, three recent sheets, newest first.
    await expect(group(page, 'Pinned')).toHaveCount(0)
    await expect(groupNames(page, 'Recent')).toHaveText(['Trip', 'Rent', 'Groceries'])
    await expect(groupCount(page, 'Recent')).toHaveText('3')
    // Rows carry the first calculation line as their preview.
    await expect(group(page, 'Recent').locator('.sheet-row-preview')).toHaveText(['nights = 6', 'rent = $2,150', 'milk = $3'])

    // Pin Rent from the header.
    await sidebar(page).getByRole('button', { name: /^Rent/ }).click()
    await expect(title(page)).toHaveText('Rent')
    const pin = header(page).getByRole('button', { name: 'Pin sheet' })
    await expect(pin).toHaveAttribute('aria-pressed', 'false')
    await pin.click()
    await expect(pin).toHaveAttribute('aria-pressed', 'true')

    await expect(groupNames(page, 'Pinned')).toHaveText(['Rent'])
    await expect(groupCount(page, 'Pinned')).toHaveText('1')
    await expect(groupNames(page, 'Recent')).toHaveText(['Trip', 'Groceries'])
    await expect(groupCount(page, 'Recent')).toHaveText('2')
    // The open sheet keeps its accent bar wherever it moves.
    await expect(group(page, 'Pinned').locator('.sheet-row')).toHaveAttribute('aria-current', 'true')

    // An edit after pinning is saved without losing the pin, across a reload.
    await page.locator('.ledger-input').click()
    await page.keyboard.press(DOC_END)
    await page.keyboard.press('Enter')
    await page.keyboard.type('rent * 12')
    await waitForSaved(page, 'Rent', '# Rent\nrent = $2,150\nrent × 12')
    await page.reload()
    await expect(groupNames(page, 'Pinned')).toHaveText(['Rent'])
    await expect(header(page).getByRole('button', { name: 'Pin sheet' })).toHaveAttribute('aria-pressed', 'true')

    // Unpinning puts it back among the recent sheets and the Pinned group goes.
    await header(page).getByRole('button', { name: 'Pin sheet' }).click()
    await expect(group(page, 'Pinned')).toHaveCount(0)
    await expect(groupCount(page, 'Recent')).toHaveText('3')
    await expect(groupNames(page, 'Recent')).toHaveText(['Rent', 'Trip', 'Groceries'])
  })

  test('hide sidebar persists across reload; the header shows the show button', async ({ page }) => {
    await page.goto('/')
    await expect(sidebar(page)).toBeVisible()
    await expect(header(page).getByRole('button', { name: 'Show sidebar' })).toHaveCount(0)
    await expect(header(page).locator('.header-logo')).toHaveCount(0)

    await sidebar(page).getByRole('button', { name: 'Hide sidebar' }).click()
    await expect(sidebar(page)).toHaveCount(0)
    await expect(header(page).getByRole('button', { name: 'Show sidebar' })).toBeVisible()
    await expect(header(page).locator('.header-logo')).toBeVisible()

    await page.reload()
    await expect(page.locator('.ledger-row').first()).toBeVisible()
    await expect(sidebar(page)).toHaveCount(0)
    await expect(header(page).getByRole('button', { name: 'Show sidebar' })).toBeVisible()
    expect(JSON.parse((await page.evaluate(() => localStorage.getItem('jotcalc-ui-v1'))) ?? '{}')).toEqual({
      state: { sidebarHidden: true, summaryOpen: true },
      version: 0,
    })

    await header(page).getByRole('button', { name: 'Show sidebar' }).click()
    await expect(sidebar(page)).toBeVisible()
    await expect(header(page).locator('.header-logo')).toHaveCount(0)
    await page.reload()
    await expect(sidebar(page)).toBeVisible()
  })

  test('a row’s relative time moves on while nothing is edited', async ({ page }) => {
    await page.clock.install({ time: new Date('2026-09-30T12:00:00') })
    await page.goto('/')
    const time = sidebar(page).locator('.sheet-row .sheet-row-time')
    await expect(time).toHaveText(['Just now'])
    await page.clock.fastForward('02:00')
    await expect(time).toHaveText(['Today'])
  })

  test('filter narrows by body text, Enter opens the highlighted match', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Groceries', 'olive oil = $12'])
    await newSheet(page, ['# Trip', 'oil change = $40'])
    await newSheet(page, ['# Rent', 'rent = $2150'])
    // Pin the OLDEST sheet, so the drawn order (Pinned, then Recent) differs
    // from newest-first order and from the Recent group alone.
    await sidebar(page).getByRole('button', { name: /^Groceries/ }).click()
    await header(page).getByRole('button', { name: 'Pin sheet' }).click()
    await expect(groupNames(page, 'Pinned')).toHaveText(['Groceries'])

    const filter = sidebar(page).getByRole('textbox', { name: 'Filter sheets' })
    await filter.fill('oil')
    // Rent has no "oil": two rows, both body matches, each showing its match.
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(2)
    await expect(groupNames(page, 'Pinned')).toHaveText(['Groceries'])
    await expect(groupNames(page, 'Recent')).toHaveText(['Trip'])
    await expect(sidebar(page).locator('.sheet-row-preview mark.match')).toHaveText(['oil', 'oil'])
    await expect(sidebar(page).locator('.sheet-row-preview')).toHaveText(['olive oil = $12', 'oil change = $40'])

    // The first drawn row is highlighted; ↓ moves to the second drawn row.
    const rows = sidebar(page).locator('.sheet-row')
    await expect(rows.nth(0)).toHaveClass(/highlighted/)
    await filter.press('ArrowDown')
    await expect(rows.nth(1)).toHaveClass(/highlighted/)
    await expect(rows.nth(1).locator('.sheet-row-name')).toHaveText('Trip')
    await filter.press('ArrowDown') // already on the last row: stays
    await expect(rows.nth(1)).toHaveClass(/highlighted/)

    await filter.press('Enter')
    await expect(title(page)).toHaveText('Trip')
    await expect(page.locator('.ledger-input')).toHaveValue('# Trip\noil change = $40')
    // The filter clears and the editor takes the keyboard.
    await expect(filter).toHaveValue('')
    await expect(page.locator('.ledger-input')).toBeFocused()
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(3)

    // No match says so; Esc clears it, a second Esc goes back to the editor.
    await filter.fill('zzz')
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(0)
    await expect(sidebar(page).locator('.sidebar-empty')).toHaveText('No sheet has “zzz” in its name or text.')
    await filter.press('Escape')
    await expect(filter).toHaveValue('')
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(3)
    await filter.press('Escape')
    await expect(page.locator('.ledger-input')).toBeFocused()
  })
})

test.describe('Empty sheet', () => {
  test('clicking an example inserts it and the value appears', async ({ page }) => {
    await page.goto('/')
    const examples = page.getByRole('region', { name: 'Examples' })
    await expect(examples).toBeVisible()
    const rows = examples.locator('.example-row')
    await expect(rows).toHaveCount(6)
    await expect(rows.nth(4).locator('.example-line')).toHaveText('rent × 12')
    // ADR-20260930-001: `rent × 12` keeps rent's currency, as the NewSheet artboard shows.
    await expect(rows.nth(4).locator('.example-result')).toHaveText('25,800.00 USD')

    await rows.nth(4).click()

    // Typed text through the input pipeline: `$2150` and `*` come out expanded.
    const input = page.locator('.ledger-input')
    await expect(input).toHaveValue('rent = $2,150\nrent × 12')
    await expect(input).toBeFocused()
    const values = page.locator('.ledger-row .value-cell')
    await expect(values.nth(0).locator('.value-number')).toHaveText('2,150.00')
    await expect(values.nth(0).locator('.value-unit')).toHaveText('USD')
    await expect(values.nth(1).locator('.value-number')).toHaveText('25,800.00')
    await expect(values.nth(1).locator('.value-unit')).toHaveText('USD')
    // The caret is after the insert: the next key continues the line.
    await page.keyboard.type('0')
    await expect(input).toHaveValue('rent = $2,150\nrent × 120')
    // The sheet is no longer empty.
    await expect(examples).toHaveCount(0)
  })

  test('empty sheet has no Import or Export button; Settings Import fills it, and a second import adds a sheet', async ({ page }) => {
    await page.goto('/')
    await expect(header(page).getByRole('button', { name: 'Import' })).toHaveCount(0)
    await expect(header(page).getByRole('button', { name: 'Export' })).toHaveCount(0)
    await expect(title(page)).toHaveText('Untitled')
    await expect(title(page)).toHaveClass(/untitled/)
    await expect(page.getByText('import a JotCalc file')).toHaveCount(0)

    const settings = page.getByRole('dialog', { name: 'Settings' })
    const importViaSettings = async (file: { name: string; mimeType: string; buffer: Buffer }) => {
      await page.locator('aside.sidebar').getByRole('button', { name: /^Settings/ }).click()
      const chooser = page.waitForEvent('filechooser')
      await settings.getByRole('button', { name: 'Import…' }).click()
      await (await chooser).setFiles(file)
    }

    // A file without a # line is named after the file.
    await importViaSettings({
      name: 'groceries.json',
      mimeType: 'application/json',
      buffer: sheetFile('groceries', 'milk = 3\nbread = 2.5'),
    })

    const input = page.locator('.ledger-input')
    await expect(input).toHaveValue('# groceries\nmilk = 3\nbread = 2.5')
    await expect(title(page)).toHaveText('groceries')
    await expect(title(page)).not.toHaveClass(/untitled/)
    await expect(page.locator('.ledger-row .value-number')).toHaveText(['3', '2.5'])
    // It filled the empty sheet rather than adding one.
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(1)
    await expect(header(page).getByRole('button', { name: 'Export' })).toBeVisible()
    await expect.poll(async () => (await storedSheets(page)).map((sheet) => sheet.content)).toEqual([
      '# groceries\nmilk = 3\nbread = 2.5',
    ])

    // The More menu no longer offers Import.
    await header(page).getByRole('button', { name: 'More sheet actions' }).click()
    await expect(page.getByRole('menuitem', { name: /Import/ })).toHaveCount(0)
    await page.keyboard.press('Escape')

    // From a sheet with content, Settings > Import makes a new sheet.
    await importViaSettings({ name: 'paint.json', mimeType: 'application/json', buffer: sheetFile('Paint', '# Paint\n126 in to cm\n') })
    await expect(title(page)).toHaveText('Paint')
    await expect(input).toHaveValue('# Paint\n126 in to cm')
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(2)
    await expect(groupNames(page, 'Recent')).toHaveText(['Paint', 'groceries'])
  })
})

test.describe('Header menus', () => {
  test('Export menu downloads CSV, JSON and HTML', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Trip budget', 'flights = 2 * $412'])
    const exportButton = header(page).getByRole('button', { name: 'Export' })

    const pick = async (item: string): Promise<Download> => {
      await exportButton.click()
      const menu = page.getByRole('menu', { name: 'Export this sheet' })
      await expect(menu.getByRole('menuitem')).toHaveCount(3)
      const download = page.waitForEvent('download')
      await menu.getByRole('menuitem', { name: new RegExp(`^${item}`) }).click()
      return download
    }

    const csv = await pick('CSV')
    expect(csv.suggestedFilename()).toBe('Trip_budget.csv')
    // The result column (QA fix 2026-09-30) shows the value as the ledger does.
    expect(await readDownload(csv)).toBe('line,text,result\n1,"# Trip budget",""\n2,"flights = 2 × $412","824.00 USD"')

    const json = await pick('JSON')
    expect(json.suggestedFilename()).toBe('Trip_budget.json')
    const record = JSON.parse(await readDownload(json))
    expect(record.name).toBe('Trip budget')
    expect(record.content).toBe('# Trip budget\nflights = 2 × $412')

    const html = await pick('HTML')
    expect(html.suggestedFilename()).toBe('Trip_budget.html')
    const page_ = await readDownload(html)
    expect(page_).toContain('<title>Trip budget</title>')
    expect(page_).toContain('<tr><td>2</td><td>flights = 2 × $412</td><td>824.00 USD</td></tr>')
  })

  test('Export all sheets downloads one backup with every sheet', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# One', '1 + 1'])
    await newSheet(page, ['# Two', '2 + 2'])

    await sidebar(page).getByRole('button', { name: /^Settings/ }).click()
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await expect(settings.getByText('2 sheets saved on this device')).toBeVisible()
    const download = page.waitForEvent('download')
    await settings.getByRole('button', { name: 'Export all…' }).click()
    const backup = await download
    expect(backup.suggestedFilename()).toMatch(/^jotcalc-backup-\d{4}-\d{2}-\d{2}\.json$/)
    const body = JSON.parse(await readDownload(backup))
    expect(body.app).toBe('jotcalc')
    expect(body.kind).toBe('backup')
    expect(body.version).toBe(1)
    expect(body.sheets).toHaveLength(2)
    expect(body.sheets.map((sheet: StoredSheet) => sheet.content).sort()).toEqual(['# One\n1 + 1', '# Two\n2 + 2'])
  })

  test('menus: ↓ opens on the first item, arrows wrap, Esc closes and returns focus to the button', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['2 + 3'])
    const exportButton = header(page).getByRole('button', { name: 'Export' })
    const menu = page.getByRole('menu', { name: 'Export this sheet' })

    await exportButton.focus()
    await page.keyboard.press('ArrowDown')
    await expect(menu).toBeVisible()
    await expect(exportButton).toHaveAttribute('aria-expanded', 'true')
    expect(await focusedText(page)).toBe('CSVfor spreadsheets')
    await page.keyboard.press('ArrowUp')
    expect(await focusedText(page)).toBe('HTMLweb page')
    await page.keyboard.press('ArrowDown')
    expect(await focusedText(page)).toBe('CSVfor spreadsheets')
    await page.keyboard.press('End')
    expect(await focusedText(page)).toBe('HTMLweb page')
    await page.keyboard.press('Home')
    expect(await focusedText(page)).toBe('CSVfor spreadsheets')

    await page.keyboard.press('Escape')
    await expect(menu).toHaveCount(0)
    await expect(exportButton).toBeFocused()
    await expect(exportButton).toHaveAttribute('aria-expanded', 'false')

    // Enter opens it too; Tab closes it and moves on to the next control.
    await page.keyboard.press('Enter')
    await expect(menu).toBeVisible()
    await page.keyboard.press('Tab')
    await expect(menu).toHaveCount(0)
    // The next control after Export is the summary toggle (phase 5, Main artboard).
    await expect(header(page).getByRole('button', { name: 'Summary panel' })).toBeFocused()

    // A press outside closes it.
    await exportButton.click()
    await expect(menu).toBeVisible()
    await page.locator('.ledger-input').click()
    await expect(menu).toHaveCount(0)
  })

  test('Delete sheet in the More menu asks first, then opens the next sheet', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Old', '1'])
    await newSheet(page, ['# Keep', '2'])
    await sidebar(page).getByRole('button', { name: /^Old/ }).click()
    await expect(title(page)).toHaveText('Old')
    const more = header(page).getByRole('button', { name: 'More sheet actions' })

    // Cancelled: nothing happens.
    page.once('dialog', (dialog) => void dialog.dismiss())
    await more.click()
    await page.getByRole('menuitem', { name: 'Delete sheet' }).click()
    await expect(title(page)).toHaveText('Old')
    await expect(sidebar(page).locator('.sheet-row')).toHaveCount(2)

    let message = ''
    page.once('dialog', (dialog) => {
      message = dialog.message()
      void dialog.accept()
    })
    await more.click()
    await page.getByRole('menuitem', { name: 'Delete sheet' }).click()
    await expect(title(page)).toHaveText('Keep')
    expect(message).toBe('Delete "Old"? This cannot be undone.')
    await expect(sidebar(page).locator('.sheet-row-name')).toHaveText(['Keep'])
    await expect.poll(async () => (await storedSheets(page)).map((sheet) => sheet.name)).toEqual(['Keep'])
    await expect(page.locator('.ledger-input')).toBeFocused()
  })
})

test.describe('Keyboard layer', () => {
  test('⌘\\ toggles the sidebar, ⌘F finds a sheet from anywhere, ⌘, opens Settings', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    await input.click(LINE_ONE)

    await page.keyboard.press('ControlOrMeta+Backslash')
    await expect(sidebar(page)).toHaveCount(0)
    await page.keyboard.press('ControlOrMeta+Backslash')
    await expect(sidebar(page)).toBeVisible()

    // ⌘F brings the sidebar back if it is hidden, and focuses the filter.
    await page.keyboard.press('ControlOrMeta+Backslash')
    await expect(sidebar(page)).toHaveCount(0)
    await input.click(LINE_ONE)
    await page.keyboard.press('ControlOrMeta+f')
    await expect(sidebar(page)).toBeVisible()
    await expect(sidebar(page).getByRole('textbox', { name: 'Filter sheets' })).toBeFocused()

    // ⌘, opens the settings; while they are open no other shortcut fires.
    await input.click(LINE_ONE)
    await page.keyboard.press('ControlOrMeta+Comma')
    const settings = page.getByRole('dialog', { name: 'Settings' })
    await expect(settings).toBeVisible()
    await page.keyboard.press('ControlOrMeta+Backslash')
    await expect(sidebar(page)).toBeVisible()
    // Its footer shows the shortcut list. (Every row of that list, which is
    // the registry's, is pinned in settings.spec.ts.)
    const toggle = settings.getByRole('button', { name: /^Keyboard shortcuts/ })
    await toggle.click()
    await expect(toggle).toHaveAttribute('aria-expanded', 'true')
    await expect(settings.getByRole('region', { name: 'Keyboard shortcuts' })).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(settings).toHaveCount(0)
    // Closed for real: the shortcuts answer again.
    await page.keyboard.press('ControlOrMeta+Backslash')
    await expect(sidebar(page)).toHaveCount(0)
  })
})

test.describe('Fix round 2 (2026-09-30)', () => {
  test('Hide sidebar hands focus to Show sidebar, and Show hands it back to Hide', async ({ page }) => {
    await page.goto('/')
    await sidebar(page).getByRole('button', { name: 'Hide sidebar' }).click()
    await expect(sidebar(page)).toHaveCount(0)
    await expect(header(page).getByRole('button', { name: 'Show sidebar' })).toBeFocused()

    await page.keyboard.press('Enter')
    await expect(sidebar(page)).toBeVisible()
    await expect(sidebar(page).getByRole('button', { name: 'Hide sidebar' })).toBeFocused()
  })

  test('a reload reopens the sheet that was open, not the most recently edited one', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Older', '1 + 1'])
    await waitForSaved(page, 'Older', '# Older\n1 + 1')
    await newSheet(page, ['# Newer', '2 + 2'])
    await waitForSaved(page, 'Newer', '# Newer\n2 + 2')

    await sidebar(page).locator('.sheet-row', { hasText: 'Older' }).click()
    await expect(title(page)).toHaveText('Older')
    await page.reload()
    await expect(page.locator('.ledger-input')).toHaveValue('# Older\n1 + 1')
    await expect(title(page)).toHaveText('Older')
  })

  test('the filter names its highlighted row to assistive tech (aria-activedescendant)', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# Groceries', 'milk = $3'])
    await newSheet(page, ['# Rent', 'rent = $2,150'])
    const filter = sidebar(page).getByRole('textbox', { name: 'Filter sheets' })
    await filter.click()
    await expect(filter).not.toHaveAttribute('aria-activedescendant')
    await page.keyboard.type('r')
    const rows = sidebar(page).locator('.sheet-row')
    await expect(rows).toHaveCount(2)

    const pointsAt = async () => {
      const id = await filter.getAttribute('aria-activedescendant')
      expect(id).not.toBeNull()
      return page.locator(`[id="${id}"]`).locator('.sheet-row-name').textContent()
    }
    await expect(rows.nth(0)).toHaveClass(/highlighted/)
    expect(await pointsAt()).toBe(await rows.nth(0).locator('.sheet-row-name').textContent())
    await page.keyboard.press('ArrowDown')
    await expect(rows.nth(1)).toHaveClass(/highlighted/)
    expect(await pointsAt()).toBe(await rows.nth(1).locator('.sheet-row-name').textContent())
    // The list it points into is the one the field controls.
    const controls = await filter.getAttribute('aria-controls')
    expect(await sidebar(page).locator('nav.sidebar-list').getAttribute('id')).toBe(controls)
  })
})
