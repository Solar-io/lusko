import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'
import { readFileSync } from 'node:fs'

/** The version the built app was baked with (the release step bumps package.json). */
const BUILT_VERSION = (JSON.parse(readFileSync('package.json', 'utf8')) as { version: string }).version

/**
 * The update prompt against the built app (so 99.0.0 is newer and
 * its own version is the same). version.json is
 * answered by the test, and the page clock is faked to reach the four-hour
 * check without waiting.
 */

const FOUR_HOURS = 4 * 60 * 60 * 1000

async function serveVersion(page: Page, version: string | 'fail') {
  const requests: string[] = []
  await page.route('**/version.json*', (route) => {
    requests.push(route.request().url())
    if (version === 'fail') return route.abort()
    return route.fulfill({ json: { version } })
  })
  return requests
}

test('a newer published version shows the prompt after four hours, and Update reloads', async ({ page }) => {
  await page.clock.install()
  const requests = await serveVersion(page, '99.0.0')
  await page.goto('/')
  await expect(page.locator('textarea.ledger-input')).toBeVisible()
  await expect(page.getByRole('status').filter({ hasText: 'A new version is ready.' })).toHaveCount(0)

  await page.clock.fastForward(FOUR_HOURS)
  const notice = page.getByRole('status').filter({ hasText: 'A new version is ready.' })
  await expect(notice).toBeVisible()
  expect(requests.length).toBe(1)
  expect(requests[0]).toContain('version.json?t=')

  await page.evaluate(() => {
    ;(window as unknown as { marker: string }).marker = 'before'
  })
  await Promise.all([page.waitForNavigation(), notice.getByRole('button', { name: 'Update' }).click()])
  expect(await page.evaluate(() => (window as unknown as { marker?: string }).marker)).toBeUndefined()
})

test('the same version shows nothing', async ({ page }) => {
  await page.clock.install()
  const requests = await serveVersion(page, BUILT_VERSION)
  await page.goto('/')
  await page.clock.fastForward(FOUR_HOURS)
  await expect.poll(() => requests.length).toBe(1)
  await expect(page.getByText('A new version is ready.')).toHaveCount(0)
})

test('a failed check shows nothing', async ({ page }) => {
  await page.clock.install()
  const requests = await serveVersion(page, 'fail')
  await page.goto('/')
  await page.clock.fastForward(FOUR_HOURS)
  await expect.poll(() => requests.length).toBe(1)
  await expect(page.getByText('A new version is ready.')).toHaveCount(0)
})

test('typing is not interrupted when the prompt appears', async ({ page }) => {
  await page.clock.install()
  await serveVersion(page, '99.0.0')
  await page.goto('/')
  const editor = page.locator('textarea.ledger-input')
  await editor.click({ position: { x: 100, y: 14 } })
  await page.keyboard.type('2 + 3')
  await page.clock.fastForward(FOUR_HOURS)
  await expect(page.getByText('A new version is ready.')).toBeVisible()
  await expect(editor).toBeFocused()
  await page.keyboard.type('4')
  await expect(editor).toHaveValue('2 + 34')
})

test('the built app publishes its version at version.json', async ({ request }) => {
  const response = await request.get('/version.json')
  expect(response.ok()).toBe(true)
  expect(await response.json()).toEqual({ version: BUILT_VERSION })
})
