import type { Page } from '@playwright/test'
import { readFile } from 'node:fs/promises'
import { expect, test } from './fixtures'

/** What a person can do alone when something goes wrong: read the log, understand a failure, start clean, restore. */

const names = (page: Page) => page.locator('.sheet-row-name')
const editor = (page: Page) => page.locator('.ledger-input')

async function openSettings(page: Page) {
  await page.locator('aside.sidebar').getByRole('button', { name: /^Settings/ }).click()
  return page.getByRole('dialog', { name: 'Settings' })
}

async function typeSheet(page: Page, text: string) {
  await editor(page).click({ position: { x: 100, y: 14 } })
  await page.keyboard.type(text)
  await expect(page.getByText("Saved on this device", { exact: true })).toBeVisible()
}

/** Sheets and settings under the names used before the rename, as the previous build left them. */
async function seedEarlierData(page: Page) {
  await page.goto('/LICENSE.txt')
  await page.evaluate(
    () =>
      new Promise<void>((resolve, reject) => {
        localStorage.setItem('solve-theme-v4', '{"state":{"mode":"dark"},"version":0}')
        const request = indexedDB.open('solve-db', 50)
        request.onupgradeneeded = () => {
          request.result.createObjectStore('sheets', { keyPath: 'id' }).createIndex('updatedAt', 'updatedAt')
        }
        request.onerror = () => reject(request.error)
        request.onsuccess = () => {
          const tx = request.result.transaction('sheets', 'readwrite')
          tx.objectStore('sheets').put({ id: 'old', name: 'Old rent', content: '# Old rent\n7 * 6', updatedAt: 1000 })
          tx.oncomplete = () => {
            request.result.close()
            resolve()
          }
        }
      }),
  )
}

/** Whether the pre-rename database is there, and which pre-rename keys are. */
const earlierData = (page: Page) =>
  page.evaluate(async () => ({
    database: (await indexedDB.databases()).some((entry) => entry.name === 'solve-db'),
    keys: Object.keys(localStorage).filter((key) => key.startsWith('solve-')),
  }))

async function startClean(page: Page) {
  const settings = await openSettings(page)
  await settings.getByRole('button', { name: 'Start clean…' }).click()
  return page.getByRole('dialog', { name: 'Start clean' })
}

test('start clean: backup offered, everything deleted, earlier data stays gone, the backup restores', async ({ page }) => {
  const alerts: string[] = []
  page.on('dialog', (dialog) => {
    alerts.push(dialog.message())
    void dialog.accept()
  })
  await page.emulateMedia({ colorScheme: 'light' })
  await seedEarlierData(page)
  await page.goto('/')
  await expect(names(page)).toHaveText(['Old rent'])
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(names(page)).toHaveCount(2)
  await typeSheet(page, '# Trip')

  expect(await earlierData(page)).toEqual({ database: true, keys: ['solve-theme-v4'] })

  // Cancel deletes nothing.
  let dialog = await startClean(page)
  await dialog.getByRole('button', { name: 'Cancel' }).click()
  await page.reload()
  await expect(names(page)).toHaveText(['Trip', 'Old rent'])

  dialog = await startClean(page)
  const download = page.waitForEvent('download')
  await dialog.getByRole('button', { name: 'Export all…' }).click()
  const backup = await readFile(await (await download).path())
  await expect(dialog.getByText('never copied')).toHaveCount(0)
  await dialog.getByRole('button', { name: 'Delete everything' }).click()

  await expect(names(page)).toHaveText(['Untitled'])
  expect(await earlierData(page)).toEqual({ database: false, keys: [] })
  await expect(editor(page)).toHaveValue('')
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
  // Nor on a later launch.
  await page.reload()
  await expect(names(page)).toHaveText(['Untitled'])
  await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')

  const settings = await openSettings(page)
  const chooser = page.waitForEvent('filechooser')
  await settings.getByRole('button', { name: 'Import…' }).click()
  await (await chooser).setFiles({ name: 'backup.json', mimeType: 'application/json', buffer: backup })
  await expect.poll(() => alerts).toEqual(['Restored 2 sheets.'])
  await page.reload()
  await expect(names(page).filter({ hasText: /^Old rent$/ })).toHaveCount(1)
  await names(page).filter({ hasText: /^Trip$/ }).click()
  await expect(editor(page)).toHaveValue('# Trip')
})

test('start clean in one tab does not let another tab write its sheet back', async ({ page, context }) => {
  await page.goto('/')
  await typeSheet(page, '# Secret')
  await expect(names(page)).toHaveText(['Secret'])
  const other = await context.newPage()
  await other.goto('/')
  await expect(names(other)).toHaveText(['Secret'])

  const dialog = await startClean(page)
  await dialog.getByRole('button', { name: 'Delete everything' }).click()

  await expect(names(page)).toHaveText(['Untitled'])
  await expect(names(other)).toHaveText(['Untitled'])
})

test('the app log can be read, copied and downloaded, and holds no sheet text', async ({ page }) => {
  await page.goto('/')
  await typeSheet(page, '# Private words')
  await page.evaluate(() => console.warn('something odd happened'))

  const settings = await openSettings(page)
  await settings.getByRole('button', { name: 'View log' }).click()
  const log = page.getByRole('dialog', { name: 'App log' })
  await expect(log.getByLabel('Log lines')).toContainText('WARN something odd happened')
  await expect(log.getByLabel('Log lines')).not.toContainText('Private words')

  await log.getByRole('button', { name: 'Copy' }).click()
  await expect(log.getByText('Copied.')).toBeVisible()
  expect(await page.evaluate(() => navigator.clipboard.readText())).toContain('WARN something odd happened')

  const download = page.waitForEvent('download')
  await log.getByRole('button', { name: 'Download' }).click()
  const file = await download
  expect(file.suggestedFilename()).toBe('jotcalc-log.txt')
  expect((await readFile(await file.path())).toString()).toContain('WARN something odd happened')
})

test('a failed start says why and what to do, and start clean is still there', async ({ page }) => {
  // Blocked storage for the sheets database, until the flag is cleared.
  await page.addInitScript(() => {
    const open = indexedDB.open.bind(indexedDB)
    indexedDB.open = (name: string, version?: number) => {
      if (name === 'jotcalc-db' && sessionStorage.getItem('works') === null) {
        throw new DOMException('denied', 'SecurityError')
      }
      return open(name, version)
    }
  })
  await page.goto('/')

  await expect(page.getByRole('heading', { name: "JotCalc couldn't open your sheets" })).toBeVisible()
  await expect(page.getByRole('alert')).toHaveText(
    'The browser is blocking storage for this site. Allow site data for this site, or leave private browsing, then reload the page.',
  )
  await expect(editor(page)).toHaveCount(0)

  await page.getByRole('button', { name: 'App log' }).click()
  await expect(page.getByLabel('Log lines')).toContainText('ERROR Could not open the sheets:')
  await page.keyboard.press('Escape')

  await page.getByRole('button', { name: 'Start clean…' }).click()
  const dialog = page.getByRole('dialog', { name: 'Start clean' })
  await page.evaluate(() => sessionStorage.setItem('works', '1'))
  await dialog.getByRole('button', { name: 'Delete everything' }).click()
  await expect(names(page)).toHaveText(['Untitled'])
})

test('a failed save says why and offers the backup', async ({ page }) => {
  await page.goto('/')
  await expect(editor(page)).toBeVisible()
  await expect(names(page)).toHaveCount(1)
  await page.evaluate(() => {
    IDBObjectStore.prototype.put = () => {
      throw new DOMException('full', 'QuotaExceededError')
    }
  })
  await editor(page).click({ position: { x: 100, y: 14 } })
  await page.keyboard.type('# Unsaved')

  await expect(page.getByRole('alert')).toContainText(
    "Couldn't save on this device. This browser is out of storage space. Export a backup to keep your latest changes. Free up space on the device, then reload the page.",
  )
  const download = page.waitForEvent('download')
  await page.getByRole('alert').getByRole('button', { name: 'Export all…' }).click()
  expect((await readFile(await (await download).path())).toString()).toContain('# Unsaved')
})

test('start clean keeps earlier data that was never copied across, and says so', async ({ page }) => {
  await seedEarlierData(page)
  // A new database that already has a sheet: the earlier one is never copied, so it is the only copy.
  await page.evaluate(
    () =>
      new Promise<void>((resolve) => {
        const request = indexedDB.open('jotcalc-db', 50)
        request.onupgradeneeded = () => {
          const sheets = request.result.createObjectStore('sheets', { keyPath: 'id' })
          for (const index of ['updatedAt', 'name', 'favorite', 'folder']) sheets.createIndex(index, index)
          request.result.createObjectStore('rates', { keyPath: 'key' }).createIndex('updatedAt', 'updatedAt')
        }
        request.onsuccess = () => {
          const tx = request.result.transaction('sheets', 'readwrite')
          tx.objectStore('sheets').put({ id: 'new', name: 'New one', content: '# New one', updatedAt: 2000 })
          tx.oncomplete = () => {
            request.result.close()
            resolve()
          }
        }
      }),
  )
  await page.goto('/')
  await expect(names(page)).toHaveText(['New one'])

  const dialog = await startClean(page)
  await expect(dialog.getByText('never copied into JotCalc')).toBeVisible()
  await dialog.getByRole('button', { name: 'Delete everything' }).click()

  await expect(names(page)).toHaveText(['Untitled'])
  await page.reload()
  await expect(names(page)).toHaveText(['Untitled'])
  expect((await earlierData(page)).database).toBe(true)
})

test('a page without randomUUID (plain http) says it needs https or localhost', async ({ page }) => {
  await page.addInitScript(() => {
    Object.defineProperty(Crypto.prototype, 'randomUUID', { value: undefined })
  })
  await page.goto('/')
  await expect(page.getByRole('alert')).toHaveText(
    'JotCalc needs a secure connection, and this page was opened without one. Open it at an https address, or on localhost.',
  )
})

test('an edit that cannot be saved is not lost by opening or making another sheet', async ({ page }) => {
  await page.goto('/')
  await typeSheet(page, '# First')
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(names(page)).toHaveCount(2)
  await typeSheet(page, '# Second')
  await page.evaluate(() => {
    IDBObjectStore.prototype.put = () => {
      throw new DOMException('full', 'QuotaExceededError')
    }
  })
  await page.keyboard.press('Enter')
  await page.keyboard.type('unsaved')

  // Straight away, before the autosave has run.
  await names(page).filter({ hasText: /^First$/ }).click()
  await expect(page.getByRole('alert')).toContainText("Couldn't save on this device.")
  await expect(editor(page)).toHaveValue('# Second\nunsaved')
  // And again once the failure is on screen.
  await names(page).filter({ hasText: /^First$/ }).click()
  await page.getByRole('button', { name: /^New sheet/ }).click()
  await expect(editor(page)).toHaveValue('# Second\nunsaved')
  await expect(names(page)).toHaveCount(2)
})
