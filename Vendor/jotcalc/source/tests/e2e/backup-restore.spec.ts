import type { Browser, Download, Page } from '@playwright/test'
import { expect, sheetFile, test, newReturningContext } from './fixtures'

/**
 * Moving sheets between origins: Export all… in one browser profile, Import…
 * in another. Each context is a fresh profile with its own storage.
 */

const sidebar = (page: Page) => page.locator('aside.sidebar')
const names = (page: Page) => page.locator('.sheet-row-name')

async function typeLines(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click({ position: { x: 100, y: 14 } })
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) await page.keyboard.press('Enter')
    await page.keyboard.type(lines[i])
  }
}

async function newSheet(page: Page, lines: string[]) {
  const before = await names(page).count()
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(names(page)).toHaveCount(before + 1)
  await typeLines(page, lines)
}

async function freshPage(browser: Browser, alerts: string[] = []): Promise<Page> {
  const context = await newReturningContext(browser)
  const page = await context.newPage()
  page.on('dialog', (dialog) => {
    alerts.push(dialog.message())
    void dialog.accept()
  })
  await page.goto('/')
  await expect(page.locator('.ledger-input')).toBeVisible()
  await expect(names(page)).toHaveCount(1)
  return page
}

async function exportAll(page: Page): Promise<Buffer> {
  await sidebar(page).getByRole('button', { name: /^Settings/ }).click()
  const settings = page.getByRole('dialog', { name: 'Settings' })
  const download = page.waitForEvent('download')
  await settings.getByRole('button', { name: 'Export all…' }).click()
  const file: Download = await download
  const stream = await file.createReadStream()
  const chunks: Buffer[] = []
  for await (const chunk of stream) chunks.push(chunk as Buffer)
  await page.keyboard.press('Escape')
  return Buffer.concat(chunks)
}

async function importFile(page: Page, name: string, buffer: Buffer) {
  await sidebar(page).getByRole('button', { name: /^Settings/ }).click()
  const settings = page.getByRole('dialog', { name: 'Settings' })
  const chooser = page.waitForEvent('filechooser')
  await settings.getByRole('button', { name: 'Import…' }).click()
  await (await chooser).setFiles({ name, mimeType: 'application/json', buffer })
}

/** Each name is in the list (a fresh profile also holds its own empty Untitled sheet). */
async function expectSheets(page: Page, wanted: string[]) {
  for (const name of wanted) await expect(names(page).filter({ hasText: new RegExp(`^${name}$`) })).toHaveCount(1)
}

async function threeSheets(page: Page) {
  await typeLines(page, ['# Rent', '1200 + 300'])
  await newSheet(page, ['# Trip', '50 * 3'])
  await newSheet(page, ['# Gifts', '20 + 5'])
  await expect(names(page)).toHaveCount(3)
}

async function openSheet(page: Page, name: string) {
  await names(page).filter({ hasText: new RegExp(`^${name}$`) }).click()
  await expect(page.getByRole('heading', { level: 1 })).toHaveText(name)
}

test.describe('restoring a backup', () => {
  test('Export all from one browser, Import in a fresh one: every sheet arrives with its content', async ({ browser }) => {
    const source = await freshPage(browser)
    await threeSheets(source)
    const backup = await exportAll(source)

    const alerts: string[] = []
    const target = await freshPage(browser, alerts)
    await importFile(target, 'jotcalc-backup-2026-11-15.json', backup)

    await expectSheets(target, ['Rent', 'Trip', 'Gifts'])
    expect(alerts).toEqual(['Restored 3 sheets.'])
    for (const [name, content] of [
      ['Rent', '# Rent\n1,200 + 300'],
      ['Trip', '# Trip\n50 × 3'],
      ['Gifts', '# Gifts\n20 + 5'],
    ]) {
      await openSheet(target, name)
      await expect(target.locator('.ledger-input')).toHaveValue(content)
    }
    // They are stored, not just shown.
    await target.reload()
    await expectSheets(target, ['Rent', 'Trip', 'Gifts'])
  })

  test('a backup written under the earlier app name restores too', async ({ browser }) => {
    const alerts: string[] = []
    const page = await freshPage(browser, alerts)
    const old = {
      app: 'solve',
      kind: 'backup',
      version: 1,
      exportedAt: '2026-10-01T00:00:00.000Z',
      sheets: [
        { id: 'o1', name: 'Old one', content: '# Old one\n7 * 6', updatedAt: 1000, favorite: true, folder: 'Unsorted' },
        { id: 'o2', name: 'Old two', content: '# Old two\n1 + 2', updatedAt: 2000 },
      ],
    }
    await importFile(page, 'solve-backup-2026-10-01.json', Buffer.from(JSON.stringify(old)))
    await expectSheets(page, ['Old one', 'Old two'])
    expect(alerts).toEqual(['Restored 2 sheets.'])
    await expect(sidebar(page).getByRole('heading', { name: /^Pinned/ })).toBeVisible()
  })

  test('a sheet edited here after the backup is not overwritten, and importing the same backup again adds nothing', async ({ browser }) => {
    const source = await freshPage(browser)
    await threeSheets(source)
    const backup = await exportAll(source)

    const alerts: string[] = []
    const target = await freshPage(browser, alerts)
    await importFile(target, 'b.json', backup)
    await expectSheets(target, ['Rent', 'Trip', 'Gifts'])
    const count = await names(target).count()

    await openSheet(target, 'Rent')
    await target.locator('.ledger-input').click()
    await target.keyboard.press('Control+End')
    await target.keyboard.type(' + 1')
    await expect(target.locator('.ledger-input')).toHaveValue('# Rent\n1,200 + 300 + 1')

    await importFile(target, 'b.json', backup)
    await expect.poll(() => alerts.length).toBe(2)
    expect(alerts[1]).toBe('Kept 3 sheets as they are: already up to date or edited since.')
    await expect(names(target)).toHaveCount(count)
    await openSheet(target, 'Rent')
    await expect(target.locator('.ledger-input')).toHaveValue('# Rent\n1,200 + 300 + 1')
  })

  test('a damaged backup gives an error and imports nothing', async ({ browser }) => {
    const alerts: string[] = []
    const page = await freshPage(browser, alerts)
    const before = await names(page).count()
    const damaged = {
      app: 'jotcalc',
      kind: 'backup',
      version: 1,
      sheets: [{ id: 'x', name: 'X', content: '# X', updatedAt: 1 }, { id: 'y' }],
    }
    await importFile(page, 'bad.json', Buffer.from(JSON.stringify(damaged)))
    await expect.poll(() => alerts.length).toBe(1)
    expect(alerts[0]).toBe("Couldn't import bad.json. Sheet 2 has no name or content. Nothing was imported. Choose a file made by Export all… or Export > JSON.")
    await expect(names(page)).toHaveCount(before)
  })

  test('a single-sheet export imports as one sheet', async ({ browser }) => {
    const page = await freshPage(browser)
    await importFile(page, 'Paint.json', sheetFile('Paint', '# Paint\n126 in to cm'))
    await expect(page.locator('.ledger-input')).toHaveValue('# Paint\n126 in to cm')
    await expect(names(page)).toHaveCount(1)
  })

  test('the file picker offers only JSON files', async ({ browser }) => {
    const page = await freshPage(browser)
    await expect(page.locator('input[type=file]')).toHaveAttribute('accept', '.json,application/json')
  })

  test('a text file is refused and creates nothing', async ({ browser }) => {
    const alerts: string[] = []
    const page = await freshPage(browser, alerts)
    const before = await names(page).count()
    await importFile(page, 'groceries.txt', Buffer.from('# groceries\nmilk = 3\n'))
    await expect.poll(() => alerts.length).toBe(1)
    expect(alerts[0]).toBe("Couldn't import groceries.txt. Only .json files exported from JotCalc can be imported. Nothing was imported. Choose a file made by Export all… or Export > JSON.")
    await expect(names(page)).toHaveCount(before)
    await expect(page.locator('.ledger-input')).toHaveValue('')
  })

  test('JSON that JotCalc did not export is refused and creates nothing', async ({ browser }) => {
    const alerts: string[] = []
    const page = await freshPage(browser, alerts)
    const before = await names(page).count()
    await importFile(page, 'notes.json', Buffer.from('{"hello":"world"}'))
    await expect.poll(() => alerts.length).toBe(1)
    expect(alerts[0]).toBe("Couldn't import notes.json. This file is not a sheet or backup exported from JotCalc. Nothing was imported. Choose a file made by Export all… or Export > JSON.")
    await expect(names(page)).toHaveCount(before)
  })
})
