import { expect, sheetFile, test } from './fixtures'
import type { Locator, Page } from '@playwright/test'

/**
 * Settings dialog e2e (phase 6: G1-G6; Settings artboard with Light / Dark /
 * Auto in place of its theme cards), against the built app.
 *
 * Each test starts from empty storage. Expected values are written out by
 * hand: colours from the handoff token table, sizes from editorPrefsStore's
 * documented rhythm (15px -> 28px rows, 17 -> 32, 12 -> 22).
 */

const LINE_ONE = { position: { x: 100, y: 14 } }
const CORS = { 'access-control-allow-origin': '*' }

async function typeLines(page: Page, lines: string[]) {
  await page.locator('.ledger-input').click(LINE_ONE)
  for (let i = 0; i < lines.length; i += 1) {
    if (i > 0) await page.keyboard.press('Enter')
    await page.keyboard.type(lines[i])
  }
}

const settings = (page: Page) => page.getByRole('dialog', { name: 'Settings' })
const settingsButton = (page: Page) => page.locator('aside.sidebar').getByRole('button', { name: /^Settings/ })
const css = (locator: Locator, property: string) =>
  locator.evaluate((el, prop) => getComputedStyle(el).getPropertyValue(prop), property)

test.describe('Settings', () => {
  test('⌘, and the sidebar button open Settings; Done and Esc close it', async ({ page }) => {
    await page.goto('/')
    const input = page.locator('.ledger-input')
    const button = settingsButton(page)
    await typeLines(page, ['12'])

    // ⌘, from the editor. Esc closes, and the editor has the keyboard again,
    // with its caret where it was (after the 2, not back at the start).
    await page.keyboard.press('ControlOrMeta+Comma')
    await expect(settings(page)).toBeVisible()
    await expect(button).toHaveAttribute('aria-expanded', 'true')
    await page.keyboard.press('Escape')
    await expect(settings(page)).toBeHidden()
    await expect(input).toBeFocused()
    await page.keyboard.type('3')
    await expect(input).toHaveValue('123')
    // Closed in the app's state too, not only on screen: ⌘, opens it again.
    await expect(button).toHaveAttribute('aria-expanded', 'false')
    await page.keyboard.press('ControlOrMeta+Comma')
    await expect(settings(page)).toBeVisible()
    await settings(page).getByRole('button', { name: 'Done' }).click()
    await expect(settings(page)).toBeHidden()

    // The sidebar button; focus comes back to it from the close button and from Esc.
    await button.click()
    await expect(settings(page)).toBeVisible()
    await settings(page).getByRole('button', { name: 'Close settings' }).click()
    await expect(settings(page)).toBeHidden()
    await expect(button).toBeFocused()
    await button.click()
    await expect(settings(page)).toBeVisible()
    await page.keyboard.press('Escape')
    await expect(settings(page)).toBeHidden()
    await expect(button).toBeFocused()

    // A press on the scrim closes it; a press inside does not.
    await button.click()
    await settings(page).getByRole('heading', { name: 'Settings' }).click()
    await expect(settings(page)).toBeVisible()
    await page.mouse.click(1200, 700)
    await expect(settings(page)).toBeHidden()
  })

  test('Tab stays inside Settings, wrapping both ways; the page behind is inert', async ({ page }) => {
    await page.goto('/')
    await settingsButton(page).click()
    const dialog = settings(page)
    await expect(dialog).toBeVisible()
    expect(await dialog.evaluate((el) => el.matches(':modal'))).toBe(true)

    const close = dialog.getByRole('button', { name: 'Close settings' })
    const done = dialog.getByRole('button', { name: 'Done' })
    // Tab starts at the first control.
    await page.keyboard.press('Tab')
    await expect(close).toBeFocused()
    await page.keyboard.press('Tab')
    await expect(dialog.getByRole('group', { name: 'Theme', exact: true }).getByRole('button', { name: 'Light' })).toBeFocused()
    // Past the last control it comes back round, and Shift+Tab goes the other way.
    await done.focus()
    await page.keyboard.press('Tab')
    await expect(close).toBeFocused()
    await page.keyboard.press('Shift+Tab')
    await expect(done).toBeFocused()
  })

  test('text size stepper changes the ledger row height; typeface changes the computed font', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['48 in to cm'])
    const row = page.locator('.ledger-row').first()
    const input = page.locator('.ledger-input')
    expect(await css(row, 'height')).toBe('28px')

    await settingsButton(page).click()
    const dialog = settings(page)
    const value = dialog.getByRole('group', { name: 'Text size' }).locator('output')
    const preview = dialog.locator('.settings-preview')
    await expect(value).toHaveText('15 px')

    await dialog.getByRole('button', { name: 'Increase text size' }).click()
    await dialog.getByRole('button', { name: 'Increase text size' }).click()
    await expect(value).toHaveText('17 px')
    await expect.poll(() => css(row, 'height')).toBe('32px')
    expect(await css(input, 'font-size')).toBe('17px')
    // The preview follows, row for row.
    expect(await css(preview.locator('.preview-row').first(), 'height')).toBe('32px')
    expect(await css(preview, 'font-size')).toBe('17px')

    // Down to the smallest size, where A− stops.
    const smaller = dialog.getByRole('button', { name: 'Decrease text size' })
    for (let step = 0; step < 5; step += 1) await smaller.click()
    await expect(value).toHaveText('12 px')
    await expect.poll(() => css(row, 'height')).toBe('22px')
    await expect(smaller).toBeDisabled()

    const faces = dialog.getByRole('group', { name: 'Typeface' })
    await expect(faces.getByRole('button')).toHaveText(['Serif', 'Sans', 'Mono', 'System'])
    await expect(faces.getByRole('button', { name: 'Mono' })).toHaveAttribute('aria-pressed', 'true')
    await faces.getByRole('button', { name: 'Serif' }).click()
    await expect(faces.getByRole('button', { name: 'Serif' })).toHaveAttribute('aria-pressed', 'true')
    await expect(faces.getByRole('button', { name: 'Mono' })).toHaveAttribute('aria-pressed', 'false')
    await expect(page.locator('html')).toHaveAttribute('data-editor-font', 'serif')
    expect(await css(input, 'font-family')).toMatch(/^ui-serif/)
    expect(await css(preview, 'font-family')).toMatch(/^ui-serif/)

    // Both choices are kept.
    await page.reload()
    await expect(page.locator('.ledger-row').first()).toBeVisible()
    expect(await css(page.locator('.ledger-row').first(), 'height')).toBe('22px')
    expect(await css(page.locator('.ledger-input'), 'font-family')).toMatch(/^ui-serif/)
  })

  test('Refresh now updates the rates line', async ({ page }) => {
    // Both rate hosts answer from fixtures; the bitcoin price changes between refreshes.
    let usdPerCoin = 42000
    await page.route('https://api.coingecko.com/**', (route) => {
      const ids = (new URL(route.request().url()).searchParams.get('ids') ?? '').split(',')
      return route.fulfill({ json: Object.fromEntries(ids.map((id) => [id, { usd: usdPerCoin }])), headers: CORS })
    })
    await page.route('https://api.frankfurter.dev/**', (route) => {
      const to = new URL(route.request().url()).searchParams.get('to') ?? ''
      return route.fulfill({ json: { rates: { [to]: 0.5 }, date: '2026-09-30' }, headers: CORS })
    })
    await page.clock.install({ time: new Date('2026-09-30T12:00:00') })

    const bitcoin = page.waitForResponse((res) => res.url().includes('ids=bitcoin'))
    await page.goto('/')
    await bitcoin
    // Let the boot refresh write the fetched rate into the engine map.
    await page.waitForTimeout(300)
    // ADR-20260930-001: `1 BTC` stays in BTC; converting is what reads the rate.
    await typeLines(page, ['1 BTC in USD'])
    const value = page.locator('.value-cell .ink').first()
    await expect(value).toHaveText('42,000.00')

    await page.clock.fastForward('14:00')
    await settingsButton(page).click()
    const line = settings(page).locator('.rates-line')
    await expect(line).toHaveText('Updated 14 minutes ago. Refreshes hourly while you are online.')

    usdPerCoin = 43000
    await settings(page).getByRole('button', { name: 'Refresh now' }).click()
    await expect(line).toHaveText('Updated just now. Refreshes hourly while you are online.')
    // The new rate reaches the sheet without an edit.
    await settings(page).getByRole('button', { name: 'Done' }).click()
    await expect(value).toHaveText('43,000.00')
  })

  test('the shortcut list shows ⌘K, ⌘N, ⌘F, ⌘\\, ⌘, and ⌘/ from the registry; ⌘/ opens Settings on it', async ({
    page,
  }) => {
    await page.goto('/')
    await page.locator('.ledger-input').click(LINE_ONE)
    await page.keyboard.press('ControlOrMeta+Slash')
    const dialog = settings(page)
    await expect(dialog).toBeVisible()
    const list = dialog.getByRole('region', { name: 'Keyboard shortcuts' })
    await expect(list).toBeInViewport()
    const toggle = dialog.getByRole('button', { name: /^Keyboard shortcuts/ })
    await expect(toggle).toHaveAttribute('aria-expanded', 'true')

    const mac = process.platform === 'darwin'
    const mod = mac ? '⌘' : 'Ctrl+'
    // ⌘/ itself is not a row (the footer button already shows it, and it
    // opened this list); the editor's own keys, Tab first, are.
    await expect(list.locator('.shortcut-row')).toHaveCount(16)
    await expect(list.locator('.shortcut-keys')).toHaveText([
      `${mod}K`,
      `${mod}N`,
      `${mod}F`,
      mac ? '⇧⌘C' : 'Ctrl+Shift+C',
      `${mod}\\`,
      `${mod}.`,
      `${mod},`,
      '↑↓',
      'Enter',
      'Esc',
      'Tab',
      '↑↓',
      'Esc',
      mac ? '⌘Z' : 'Ctrl+Z',
      mac ? '⇧⌘Z' : 'Ctrl+Shift+Z',
      mac ? '⌘-click' : 'Ctrl-click',
    ])
    await expect(list.locator('.shortcut-action')).toHaveText([
      'Search or run a command',
      'New sheet',
      'Find a sheet',
      "Copy this line's value",
      'Show or hide the sidebar',
      'Show or hide the summary',
      'Open settings',
      'Move through sheets',
      'Open sheet',
      'Clear filter',
      'Accept the highlighted suggestion',
      'Move through suggestions',
      'Dismiss suggestions',
      'Undo',
      'Redo',
      'Scrub the number on a line',
    ])
    // "Keyboard shortcuts" is the list heading and the footer button (⌘/), not a row as well.
    await expect(dialog.getByText('Keyboard shortcuts', { exact: true })).toHaveCount(2)

    // The footer button hides it again.
    await toggle.click()
    await expect(list).toHaveCount(0)
    await expect(toggle).toHaveAttribute('aria-expanded', 'false')
  })

  test('the scrim and the dialog surface are the handoff colours in dark and in light', async ({ page }) => {
    const want = {
      dark: { scrim: 'rgba(17, 17, 27, 0.66)', surface: 'rgb(24, 24, 37)', border: 'rgb(69, 71, 90)' },
      light: { scrim: 'rgba(27, 26, 22, 0.32)', surface: 'rgb(253, 252, 249)', border: 'rgb(214, 209, 197)' },
    }
    const schemes = ['dark', 'light'] as const
    expect(schemes).toHaveLength(2)
    for (const scheme of schemes) {
      await page.emulateMedia({ colorScheme: scheme })
      await page.goto('/')
      await expect(page.locator('html')).toHaveAttribute('data-theme', scheme)

      // Settings, then the palette: both are the same Dialog.
      await settingsButton(page).click()
      await expect(settings(page)).toBeVisible()
      const palette = page.getByRole('dialog', { name: 'Command palette' })
      for (const dialog of [settings(page), palette]) {
        if (dialog === palette) {
          await page.keyboard.press('Escape')
          await page.keyboard.press('ControlOrMeta+k')
          await expect(palette).toBeVisible()
        }
        const painted = await dialog.evaluate((el) => ({
          scrim: getComputedStyle(el, '::backdrop').backgroundColor,
          surface: getComputedStyle(el).backgroundColor,
          border: getComputedStyle(el).borderTopColor,
        }))
        expect(painted, scheme).toEqual(want[scheme])
      }
      await page.keyboard.press('Escape')
    }
  })

  test('Data: the sheet count, and Import fills a new sheet from a file', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['# One', '1 + 1'])
    await settingsButton(page).click()
    await expect(settings(page).getByText('1 sheet saved on this device')).toBeVisible()

    const chooser = page.waitForEvent('filechooser')
    await settings(page).getByRole('button', { name: 'Import…' }).click()
    await (await chooser).setFiles({ name: 'paint.json', mimeType: 'application/json', buffer: sheetFile('Paint', '# Paint\n126 in to cm\n') })
    // Settings stepped aside for the file picker; the file is a new sheet.
    await expect(settings(page)).toHaveCount(0)
    await expect(page.locator('header.sheet-header').getByRole('heading', { level: 1 })).toHaveText('Paint')
    await expect(page.locator('.ledger-input')).toHaveValue('# Paint\n126 in to cm')

    await settingsButton(page).click()
    await expect(settings(page).getByText('2 sheets saved on this device')).toBeVisible()
  })

  test('line numbers keep the mono face when the editor typeface is Serif or Sans', async ({ page }) => {
    await page.goto('/')
    await typeLines(page, ['2 + 3'])
    const gutter = page.locator('.ledger-row .row-number').first()
    const input = page.locator('.ledger-input')
    await settingsButton(page).click()
    const faces = settings(page).getByRole('group', { name: 'Typeface' })
    const choices = ['Serif', 'Sans'] as const
    expect(choices).toHaveLength(2)
    for (const face of choices) {
      await faces.getByRole('button', { name: face }).click()
      await expect(page.locator('html')).toHaveAttribute('data-editor-font', face.toLowerCase())
      // The expression takes the chosen face…
      expect(await css(input, 'font-family')).not.toMatch(/IBM Plex Mono/)
      // …the line numbers do not.
      expect(await css(gutter, 'font-family')).toMatch(/^"?IBM Plex Mono"?,/)
    }
  })
})
