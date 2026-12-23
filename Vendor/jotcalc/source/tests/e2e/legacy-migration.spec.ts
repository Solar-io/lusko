import type { Page } from '@playwright/test'
import { expect, test } from './fixtures'

/**
 * Someone who used the app before the rename has their sheets and settings
 * under the earlier names. These tests seed those names the way the previous
 * build left them (database at schema v5, which IndexedDB stores as 50), then
 * load the current build.
 *
 * Seeding happens on a static file of the same origin, so the app has not run
 * yet and has not created anything under the new names.
 */

const SEED_PATH = '/LICENSE.txt'

type Row = { id: string; name: string; content: string; updatedAt: number; favorite?: boolean }

const OLD_SHEETS: Row[] = [
  { id: 'old-rent', name: 'Rent', content: '# Rent\n1200 + 300', updatedAt: 1000 },
  { id: 'old-trip', name: 'Trip', content: '# Trip\n50 * 3', updatedAt: 2000 },
  { id: 'old-pinned', name: 'Pinned one', content: '# Pinned one\n7 * 6', updatedAt: 500, favorite: true },
]

async function seedOldData(page: Page, rows: Row[] = OLD_SHEETS) {
  await page.goto(SEED_PATH)
  await page.evaluate(
    (sheets) =>
      new Promise<void>((resolve, reject) => {
        const request = indexedDB.open('solve-db', 50)
        request.onupgradeneeded = () => {
          const database = request.result
          const store = database.createObjectStore('sheets', { keyPath: 'id' })
          for (const index of ['updatedAt', 'name', 'favorite', 'folder']) store.createIndex(index, index)
          database.createObjectStore('rates', { keyPath: 'key' }).createIndex('updatedAt', 'updatedAt')
        }
        request.onerror = () => reject(request.error)
        request.onsuccess = () => {
          const database = request.result
          const tx = database.transaction('sheets', 'readwrite')
          for (const row of sheets) tx.objectStore('sheets').put(row)
          tx.oncomplete = () => {
            database.close()
            resolve()
          }
          tx.onerror = () => reject(tx.error)
        }
      }),
    rows,
  )
  await page.evaluate(() => {
    localStorage.setItem('solve-theme-v4', '{"state":{"mode":"dark"},"version":0}')
    localStorage.setItem('solve-editor-prefs', '{"state":{"font":"mono","size":15},"version":0}')
    localStorage.setItem('solve-ui-v1', '{"state":{"sidebarHidden":false,"summaryOpen":true},"version":0}')
    localStorage.setItem('solve-open-sheet-v1', 'old-rent')
    localStorage.setItem('solve-last-seen-version', '0.0.1')
  })
}

/** Every row of a database's sheets table, or null when the database does not exist. */
function readSheets(page: Page, name: string): Promise<Row[] | null> {
  return page.evaluate(
    (dbName) =>
      new Promise<Row[] | null>((resolve, reject) => {
        const request = indexedDB.open(dbName)
        let existed = true
        request.onupgradeneeded = () => {
          existed = false
          request.transaction?.abort()
        }
        request.onerror = () => (existed ? reject(request.error) : resolve(null))
        request.onsuccess = () => {
          const database = request.result
          const all = database.transaction('sheets').objectStore('sheets').getAll()
          all.onsuccess = () => {
            database.close()
            resolve(all.result as Row[])
          }
          all.onerror = () => reject(all.error)
        }
      }),
    name,
  )
}

const sheetNames = (page: Page) => page.locator('.sheet-row-name')

test.describe('carrying earlier data across', () => {
  test('sheets, theme, editor prefs and the open sheet from the earlier names all appear', async ({ page }) => {
    await seedOldData(page)
    await page.emulateMedia({ colorScheme: 'light' })
    await page.goto('/')

    await expect(sheetNames(page)).toHaveText(['Pinned one', 'Trip', 'Rent'])
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Rent')
    await expect(page.locator('.ledger-input')).toHaveValue('# Rent\n1200 + 300')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
    await expect(page.locator('html')).toHaveAttribute('data-editor-font', 'mono')

    const stored = await readSheets(page, 'jotcalc-db')
    expect(stored?.map((row) => row.id).sort()).toEqual(['old-pinned', 'old-rent', 'old-trip'])
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-open-sheet-v1'))).toBe('old-rent')
  })

  test('the earlier database and keys are left exactly as they were', async ({ page }) => {
    await seedOldData(page)
    await page.goto('/')
    await expect(sheetNames(page)).toHaveCount(3)

    const byId = (rows: Row[] | null) => [...(rows ?? [])].sort((a, b) => a.id.localeCompare(b.id))
    expect(byId(await readSheets(page, 'solve-db'))).toEqual(byId(OLD_SHEETS))
    expect(await page.evaluate(() => localStorage.getItem('solve-theme-v4'))).toBe('{"state":{"mode":"dark"},"version":0}')
    expect(await page.evaluate(() => localStorage.getItem('solve-open-sheet-v1'))).toBe('old-rent')
    expect(await page.evaluate(() => localStorage.getItem('solve-last-seen-version'))).toBe('0.0.1')
  })

  test('a second launch does not duplicate sheets, and new work stays', async ({ page }) => {
    await seedOldData(page)
    await page.goto('/')
    await expect(sheetNames(page)).toHaveCount(3)

    await page.reload()
    await expect(sheetNames(page)).toHaveCount(3)
    expect((await readSheets(page, 'jotcalc-db'))?.length).toBe(3)

    // New work after the copy stays, and nothing is copied a second time.
    await page.getByRole('button', { name: /^New sheet/ }).click()
    await expect(sheetNames(page)).toHaveCount(4)
    await page.reload()
    await expect(sheetNames(page)).toHaveCount(4)
  })

  test('data already under the new names is never overwritten', async ({ page }) => {
    await seedOldData(page)
    await page.evaluate(() => {
      localStorage.setItem('jotcalc-theme-v4', '{"state":{"mode":"light"},"version":0}')
      localStorage.setItem('jotcalc-open-sheet-v1', 'old-trip')
    })
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')

    await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
    await expect(page.getByRole('heading', { level: 1 })).toHaveText('Trip')
  })

  test('once the copy is marked done, the earlier database is not read again', async ({ page }) => {
    await seedOldData(page)
    await page.evaluate(() => {
      localStorage.setItem('jotcalc-legacy-db-migrated', '1')
    })
    await page.goto('/')
    await expect(sheetNames(page)).toHaveCount(1)
    expect((await readSheets(page, 'jotcalc-db'))?.length).toBe(1)
  })

  test('a theme saved under the oldest earlier key still migrates', async ({ page }) => {
    await page.goto(SEED_PATH)
    await page.evaluate(() => {
      localStorage.setItem('solve-theme-v3', '{"state":{"mode":"mocha","accent":"blue"},"version":0}')
    })
    await page.emulateMedia({ colorScheme: 'light' })
    await page.goto('/')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-theme-v4'))).toContain('"mode":"dark"')
  })

  test('a fresh install makes no earlier database', async ({ page }) => {
    await page.goto('/')
    await expect(page.locator('.ledger-input')).toBeVisible()
    expect(await readSheets(page, 'solve-db')).toBeNull()
  })
})
