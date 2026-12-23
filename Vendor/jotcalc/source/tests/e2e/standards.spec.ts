import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * First-run notice ("About using JotCalc") and the in-app problem reporter, against the built
 * app. A plain build has no usage endpoint and no report settings, so the notice says it sends no
 * usage information and the report dialog only copies text and never reaches a server.
 */

const notice = (page: Page) => page.getByRole('dialog', { name: 'About using JotCalc' })
const settings = (page: Page) => page.getByRole('dialog', { name: 'Settings' })
const reportDialog = (page: Page) => page.locator('.rpt')

async function openSettings(page: Page) {
  await page.keyboard.press('ControlOrMeta+,')
  await expect(settings(page)).toBeVisible()
}

test.describe('First-run notice', () => {
  test.use({ disclaimerSeen: false })

  test('a fresh profile sees it once; Got it remembers; Settings > About reopens it', async ({ page }) => {
    await page.goto('/')
    await expect(notice(page)).toBeVisible()
    await expect(notice(page).getByText('No warranty.')).toBeVisible()
    await expect(notice(page).getByText('Your data and backups.')).toBeVisible()
    // This build has no usage endpoint, so it says nothing is sent.
    await expect(notice(page).getByText('This build sends no usage information.')).toBeVisible()
    await expect(notice(page).getByText(/that the app was opened/)).toHaveCount(0)

    await notice(page).getByRole('button', { name: 'Got it' }).click()
    await expect(notice(page)).toHaveCount(0)
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-disclaimer-v1'))).toBe('1')

    // A reload is the same browser: it does not come back by itself.
    await page.reload()
    await expect(page.locator('.ledger-input')).toBeVisible()
    await expect(notice(page)).toHaveCount(0)

    await openSettings(page)
    await settings(page).getByRole('button', { name: 'Read' }).click()
    await expect(notice(page)).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(notice(page)).toHaveCount(0)
  })

  test('Esc dismisses it for good too', async ({ page }) => {
    await page.goto('/')
    await expect(notice(page)).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(notice(page)).toHaveCount(0)
    await page.reload()
    await expect(page.locator('.ledger-input')).toBeVisible()
    await expect(notice(page)).toHaveCount(0)
  })
})

test.describe('A returning visitor', () => {
  test('does not see the notice on load', async ({ page }) => {
    await page.goto('/')
    await expect(page.locator('.ledger-input')).toBeVisible()
    await expect(notice(page)).toHaveCount(0)
  })
})

test.describe('Report a problem', () => {
  test('a build without report settings shows no Report a problem entry in Settings > About', async ({ page }) => {
    const reportRequests: string[] = []
    page.on('request', (request) => {
      if (/\/v1\/reports/.test(request.url())) reportRequests.push(request.url())
    })
    await page.goto('/')
    await expect(page.locator('.ledger-input')).toBeVisible()
    await openSettings(page)
    await expect(settings(page)).toBeVisible()
    await expect(settings(page).getByRole('button', { name: 'Report a problem' })).toHaveCount(0)
    await expect(settings(page).getByText(/copy report|github/i)).toHaveCount(0)
    expect(reportRequests).toEqual([])
  })

  test('a build without report settings has no "Report a problem" command and its shortcut does nothing', async ({ page }) => {
    await page.goto('/')
    await expect(page.locator('.ledger-input')).toBeVisible()
    await page.keyboard.press('ControlOrMeta+k')
    const palette = page.getByRole('dialog', { name: 'Command palette' })
    await expect(palette).toBeVisible()
    await page.keyboard.type('report a prob')
    await expect(palette.getByText('Report a problem')).toHaveCount(0)
    await page.keyboard.press('Escape')
    await page.keyboard.press('Control+Alt+b')
    await expect(reportDialog(page)).toHaveCount(0)
  })
})
