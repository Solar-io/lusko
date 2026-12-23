import { expect, test } from './fixtures'
import type { Page } from '@playwright/test'

/**
 * Theme e2e: Light / Dark / Auto, and the chosen light and dark palettes,
 * against the built app.
 *
 * Every context starts with empty storage, so the app boots in Auto and the
 * emulated `prefers-color-scheme` decides what is painted.
 *
 * Expected colours are copied by hand from the token table in
 * docs/design_handoff_2026-09-30/README.md. They are never read from
 * src/index.css, so a changed value there fails here.
 */

type Scheme = 'dark' | 'light'

const HANDOFF_TOKENS: Record<Scheme, Record<string, string>> = {
  dark: {
    '--bg-shell': '#11111B',
    '--bg-editor': '#1E1E2E',
    '--bg-panel': '#181825',
    '--bg-summary': '#181825',
    '--bg-dialog': '#181825',
    '--bg-popover': '#313244',
    '--bg-selected-row': '#313244',
    '--bg-pressed': '#313244',
    '--divider': '#313244',
    '--border': '#45475A',
    '--ink': '#CDD6F4',
    '--ink-soft': '#BAC2DE',
    '--muted': '#A6ADC8',
    '--faint': '#7F849C',
    '--accent': '#B4BEFE',
    '--accent-text': '#B4BEFE',
    '--accent-tint': 'rgba(180,190,254,0.10)',
    '--accent-border': 'rgba(180,190,254,0.35)',
    '--row-current': 'rgba(180,190,254,0.07)',
    '--selection': 'rgba(180,190,254,0.24)',
    '--variable': '#F5C2E7',
    '--unit': '#94E2D5',
    '--section': '#74C7EC',
    '--error': '#F38BA8',
    '--status-ok': '#A6E3A1',
    '--btn-primary-bg': '#B4BEFE',
    '--btn-primary-fg': '#11111B',
    '--key-num': '#313244',
    '--key-op': '#45475A',
    '--scrim': 'rgba(17,17,27,0.66)',
  },
  light: {
    '--bg-shell': '#E8E5DD',
    '--bg-editor': '#FDFCF9',
    '--bg-panel': '#F2EFE8',
    '--bg-summary': '#F7F5F0',
    '--bg-dialog': '#FDFCF9',
    '--bg-popover': '#FFFFFF',
    '--bg-selected-row': '#FFFFFF',
    '--bg-pressed': '#F2EFE8',
    '--divider': '#E6E2D8',
    '--border': '#D6D1C5',
    '--ink': '#1B1A16',
    '--ink-soft': '#45423B',
    '--muted': '#6A655B',
    '--faint': '#7A7469',
    '--accent': '#EBA21A',
    '--accent-text': '#7F5200',
    '--accent-tint': '#FCF0D2',
    '--accent-border': '#F0DDA6',
    '--row-current': 'rgba(235,162,26,0.10)',
    '--selection': 'rgba(235,162,26,0.26)',
    '--variable': '#1F4E8C',
    '--unit': '#1C6644',
    '--section': '#7F5200',
    '--error': '#A2301A',
    '--status-ok': '#2E9A68',
    '--btn-primary-bg': '#1B1A16',
    '--btn-primary-fg': '#FDFCF9',
    '--key-num': '#FFFFFF',
    '--key-op': '#D6D1C5',
    '--scrim': 'rgba(27,26,22,0.32)',
  },
}

/** `#RRGGBB`, `rgb(...)` or `rgba(...)` as [r, g, b, a]. */
function channels(colour: string): [number, number, number, number] {
  const hex = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(colour.trim())
  if (hex) return [parseInt(hex[1], 16), parseInt(hex[2], 16), parseInt(hex[3], 16), 1]
  const fn = /^rgba?\(([^)]+)\)$/.exec(colour.trim())
  if (!fn) throw new Error(`not a colour: "${colour}"`)
  const parts = fn[1].split(',').map((part) => Number(part.trim()))
  return [parts[0], parts[1], parts[2], parts[3] ?? 1]
}

function expectColour(actual: string, expected: string, label: string) {
  const [r, g, b, a] = channels(actual)
  const [er, eg, eb, ea] = channels(expected)
  expect([r, g, b], label).toEqual([er, eg, eb])
  expect(a, `${label} alpha`).toBeCloseTo(ea, 3)
}

/** What each token resolves to in the browser, as a computed colour. */
async function resolveTokens(page: Page, names: string[]): Promise<Record<string, string>> {
  return page.evaluate((tokenNames) => {
    const probe = document.createElement('span')
    document.body.appendChild(probe)
    const out: Record<string, string> = {}
    for (const name of tokenNames) {
      // A sentinel first, so an undefined token reads as the sentinel
      // instead of silently inheriting the body colour.
      probe.style.color = 'rgb(1, 2, 3)'
      probe.style.color = `var(${name}, rgb(1, 2, 3))`
      out[name] = getComputedStyle(probe).color
    }
    probe.remove()
    return out
  }, names)
}

async function computed(page: Page, selector: string, property: string): Promise<string> {
  return page
    .locator(selector)
    .first()
    .evaluate((el, prop) => getComputedStyle(el).getPropertyValue(prop), property)
}

const dataTheme = (page: Page) => page.locator('html').getAttribute('data-theme')

/**
 * Where to click to put the caret in an empty sheet: on line 1. The middle of
 * the editor is not free on an empty sheet: the example list (N2) sits there,
 * above the textarea, and a click on it inserts an example.
 */
const LINE_ONE = { position: { x: 100, y: 14 } }

const themeColorMetas = (page: Page) =>
  page.evaluate(() =>
    Array.from(document.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')).map((meta) => meta.content),
  )

/** The sidebar's Settings button opens the Settings dialog, Theme first. */
async function openSettings(page: Page) {
  await page.getByRole('button', { name: /^Settings/ }).click()
  const settings = page.getByRole('dialog', { name: 'Settings' })
  await expect(settings).toBeVisible()
  await expect(settings.getByRole('group', { name: 'Theme', exact: true })).toBeVisible()
}

test.describe('Theme', () => {
  test('tokens match the handoff table in dark and in light', async ({ page }) => {
    const schemes: Scheme[] = ['dark', 'light']
    for (const scheme of schemes) {
      await page.emulateMedia({ colorScheme: scheme })
      await page.goto('/')
      await expect(page.locator('html')).toHaveAttribute('data-theme', scheme)

      const names = Object.keys(HANDOFF_TOKENS[scheme])
      expect(names).toHaveLength(30)
      const resolved = await resolveTokens(page, names)
      for (const name of names) {
        expectColour(resolved[name], HANDOFF_TOKENS[scheme][name], `${scheme} ${name}`)
      }

      expect(await computed(page, 'html', 'color-scheme')).toBe(scheme)
    }
  })

  test('surfaces and syntax paint from the tokens in both modes', async ({ page }) => {
    // The real risk of a token rename: a class still pointing at a name that
    // no longer exists paints nothing. So read what elements actually show.
    const expected: Record<Scheme, Record<string, string>> = {
      dark: {
        shell: '#11111B',
        rail: '#181825',
        railEdge: '#313244',
        editor: '#1E1E2E',
        valueRule: '#45475A',
        searchBorder: '#45475A',
        listLabel: '#A6ADC8',
        newSheetText: '#B4BEFE',
        newSheetFill: 'rgba(180,190,254,0.10)',
        activeRow: '#313244',
        activeName: '#CDD6F4',
        lineNumber: '#7F849C',
        currentLineNumber: '#B4BEFE',
        currentRow: 'rgba(180,190,254,0.07)',
        variable: '#F5C2E7',
        operator: '#A6ADC8',
        unit: '#94E2D5',
        comment: '#7F849C',
        value: '#CDD6F4',
        valueUnit: '#A6ADC8',
        error: '#F38BA8',
      },
      light: {
        shell: '#E8E5DD',
        rail: '#F2EFE8',
        railEdge: '#E6E2D8',
        editor: '#FDFCF9',
        valueRule: '#D6D1C5',
        searchBorder: '#D6D1C5',
        listLabel: '#6A655B',
        newSheetText: '#7F5200',
        newSheetFill: '#FCF0D2',
        activeRow: '#FFFFFF',
        activeName: '#1B1A16',
        lineNumber: '#7A7469',
        currentLineNumber: '#7F5200',
        currentRow: 'rgba(235,162,26,0.10)',
        variable: '#1F4E8C',
        operator: '#6A655B',
        unit: '#1C6644',
        comment: '#7A7469',
        value: '#1B1A16',
        valueUnit: '#6A655B',
        error: '#A2301A',
      },
    }

    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await page.locator('.ledger-input').click(LINE_ONE)
    // Inserted in one go, like a paste. (Typing a note key by key is covered
    // in ledger.spec.ts.)
    await page.keyboard.insertText('// two more quotes\nrent = 2150\n48 in to cm\nnope + 1\n')
    const rows = page.locator('.ledger-row')
    await expect(rows).toHaveCount(5)
    await expect(rows.nth(1).locator('.value-cell .ink')).toHaveText('2,150')
    // The caret is on the empty last line, so rows 1-3 are not the current row.
    await expect(rows.nth(4)).toHaveClass(/current/)

    const colourOf = (selector: string, property: string) => computed(page, selector, property)
    const tokenColour = (row: number, text: RegExp) =>
      rows
        .nth(row)
        .locator('.row-expression span')
        .filter({ hasText: text })
        .first()
        .evaluate((el) => getComputedStyle(el).color)

    const schemes: Scheme[] = ['dark', 'light']
    for (const scheme of schemes) {
      const want = expected[scheme]
      expect(Object.keys(want)).toHaveLength(21)

      // Same page, same sheet: the app is in Auto, so it follows the system.
      await page.emulateMedia({ colorScheme: scheme })
      await expect(page.locator('html')).toHaveAttribute('data-theme', scheme)

      expectColour(await colourOf('body', 'background-color'), want.shell, `${scheme} shell`)
      expectColour(await colourOf('.sidebar', 'background-color'), want.rail, `${scheme} rail`)
      expectColour(await colourOf('.sidebar', 'border-right-color'), want.railEdge, `${scheme} rail edge`)
      expectColour(await colourOf('.ledger', 'background-color'), want.editor, `${scheme} editor`)
      expectColour(await colourOf('.value-rule', 'background-color'), want.valueRule, `${scheme} value rule`)
      expectColour(await colourOf('.sidebar-filter', 'border-top-color'), want.searchBorder, `${scheme} search border`)
      expectColour(await colourOf('.sidebar-group-label', 'color'), want.listLabel, `${scheme} list label`)
      expectColour(await colourOf('.new-sheet-button', 'color'), want.newSheetText, `${scheme} new sheet text`)
      expectColour(
        await colourOf('.new-sheet-button', 'background-color'),
        want.newSheetFill,
        `${scheme} new sheet fill`,
      )
      expectColour(await colourOf('.sheet-row.active', 'background-color'), want.activeRow, `${scheme} active row`)
      expectColour(await colourOf('.sheet-row.active .sheet-row-name', 'color'), want.activeName, `${scheme} active name`)

      expectColour(await colourOf('.ledger-row .row-number', 'color'), want.lineNumber, `${scheme} line number`)
      expectColour(
        await colourOf('.ledger-row.current .row-number > div', 'color'),
        want.currentLineNumber,
        `${scheme} current line number`,
      )
      expectColour(await colourOf('.ledger-row.current', 'background-color'), want.currentRow, `${scheme} current row`)

      expectColour(await tokenColour(0, /^\/\/ two more quotes$/), want.comment, `${scheme} comment`)
      expectColour(await tokenColour(1, /^rent$/), want.variable, `${scheme} variable`)
      expectColour(await tokenColour(1, /^\s*=\s*$/), want.operator, `${scheme} operator`)
      expectColour(await tokenColour(2, /^\s*cm$/), want.unit, `${scheme} unit`)
      expectColour(
        await rows.nth(2).locator('.value-cell .ink').evaluate((el) => getComputedStyle(el).color),
        want.value,
        `${scheme} value`,
      )
      expectColour(
        await rows.nth(2).locator('.value-cell .unit').evaluate((el) => getComputedStyle(el).color),
        want.valueUnit,
        `${scheme} value unit`,
      )
      expectColour(
        await rows.nth(3).locator('.value-error').evaluate((el) => getComputedStyle(el).color),
        want.error,
        `${scheme} error`,
      )
    }
  })

  test('switching theme in settings changes data-theme and survives a reload', async ({ page }) => {
    // A dark system throughout: Light can only come from the stored choice.
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')

    await openSettings(page)
    const theme = page.getByRole('group', { name: 'Theme', exact: true })
    await expect(theme.getByRole('button')).toHaveText(['Light', 'Dark', 'Auto'])
    await expect(theme.getByRole('button', { name: 'Auto' })).toHaveAttribute('aria-pressed', 'true')
    // The retired flavour cards and accent dots are gone.
    await expect(page.getByRole('group', { name: 'Accent' })).toHaveCount(0)
    await expect(page.getByRole('button', { name: /Latte|Frapp|Macchiato|Mocha/ })).toHaveCount(0)

    await theme.getByRole('button', { name: 'Light' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')
    await expect(theme.getByRole('button', { name: 'Light' })).toHaveAttribute('aria-pressed', 'true')
    expect(await themeColorMetas(page)).toEqual(['#FDFCF9', '#FDFCF9'])
    expectColour(await computed(page, '.ledger', 'background-color'), '#FDFCF9', 'light editor ground')

    await page.reload()
    await expect(page.locator('.ledger-row').first()).toBeVisible()
    expect(await dataTheme(page)).toBe('light')
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-theme-v4'))).toBe(
      '{"state":{"mode":"light","lightTheme":"honey","darkTheme":"dusk"},"version":0}',
    )
    await openSettings(page)
    await expect(page.getByRole('group', { name: 'Theme', exact: true }).getByRole('button', { name: 'Light' })).toHaveAttribute(
      'aria-pressed',
      'true',
    )
  })

  test('auto follows the system colour scheme without a reload; an explicit choice does not', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'light' })
    await page.goto('/')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'light')

    await page.emulateMedia({ colorScheme: 'dark' })
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
    expect(await themeColorMetas(page)).toEqual(['#1E1E2E', '#1E1E2E'])
    expectColour(await computed(page, '.ledger', 'background-color'), '#1E1E2E', 'dark editor ground')

    await openSettings(page)
    await expect(page.locator('.theme-note')).toHaveText('Matches your system, dark right now.')

    await page.getByRole('group', { name: 'Theme', exact: true }).getByRole('button', { name: 'Dark' }).click()
    await expect(page.locator('.theme-note')).toHaveCount(0)
    await page.emulateMedia({ colorScheme: 'light' })
    // Give a wrongly-unguarded listener the chance to act before asserting.
    await page.evaluate(() => new Promise((resolve) => requestAnimationFrame(() => requestAnimationFrame(resolve))))
    expect(await page.evaluate(() => matchMedia('(prefers-color-scheme: dark)').matches)).toBe(false)
    expect(await dataTheme(page)).toBe('dark')
  })

  test('a chosen light and dark theme: Auto moves between them with the system, and they survive a reload', async ({
    page,
  }) => {
    await page.emulateMedia({ colorScheme: 'light' })
    await page.goto('/')
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'honey')

    await openSettings(page)
    const lightThemes = page.getByRole('group', { name: 'Light theme' })
    const darkThemes = page.getByRole('group', { name: 'Dark theme' })
    // The cards' accessible names; each card's picture is hidden from them.
    expect(await lightThemes.getByRole('button').count()).toBe(5)
    for (const [index, name] of ['Honey', 'Sage', 'Harbor', 'Clay', 'Plum'].entries()) {
      await expect(lightThemes.getByRole('button').nth(index)).toHaveAccessibleName(name)
    }
    for (const [index, name] of ['Dusk', 'Ember', 'Moss', 'Fjord', 'Graphite'].entries()) {
      await expect(darkThemes.getByRole('button').nth(index)).toHaveAccessibleName(name)
    }
    expect(await darkThemes.getByRole('button').count()).toBe(5)
    await expect(lightThemes.getByRole('button', { name: 'Honey' })).toHaveAttribute('aria-pressed', 'true')
    await expect(darkThemes.getByRole('button', { name: 'Dusk' })).toHaveAttribute('aria-pressed', 'true')

    // Each card paints its own palette, whatever the app shows: the Fjord
    // card is the Fjord editor ground inside a light app.
    const fjordCard = darkThemes.getByRole('button', { name: 'Fjord' }).locator('.theme-swatch')
    expectColour(
      await fjordCard.evaluate((el) => getComputedStyle(el).backgroundColor),
      '#152029',
      'Fjord card ground',
    )

    await lightThemes.getByRole('button', { name: 'Sage' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sage')
    await expect(lightThemes.getByRole('button', { name: 'Sage' })).toHaveAttribute('aria-pressed', 'true')
    await expect(lightThemes.getByRole('button', { name: 'Honey' })).toHaveAttribute('aria-pressed', 'false')
    expect(await themeColorMetas(page)).toEqual(['#F8FAF5', '#F8FAF5'])
    expectColour(await computed(page, '.ledger', 'background-color'), '#F8FAF5', 'Sage editor ground')

    // The dark choice waits for the dark system.
    await darkThemes.getByRole('button', { name: 'Fjord' }).click()
    await expect(darkThemes.getByRole('button', { name: 'Fjord' })).toHaveAttribute('aria-pressed', 'true')
    expect(await page.locator('html').getAttribute('data-palette')).toBe('sage')

    await page.emulateMedia({ colorScheme: 'dark' })
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'fjord')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
    await expect(page.locator('.theme-note')).toHaveText('Matches your system, dark right now.')
    expect(await themeColorMetas(page)).toEqual(['#152029', '#152029'])
    expectColour(await computed(page, '.ledger', 'background-color'), '#152029', 'Fjord editor ground')
    expectColour(await computed(page, '.sidebar', 'background-color'), '#111A22', 'Fjord sidebar')

    await page.reload()
    await expect(page.locator('.ledger-row').first()).toBeVisible()
    expect(await page.evaluate(() => localStorage.getItem('jotcalc-theme-v4'))).toBe(
      '{"state":{"mode":"auto","lightTheme":"sage","darkTheme":"fjord"},"version":0}',
    )
    expect(await page.locator('html').getAttribute('data-palette')).toBe('fjord')
    await page.emulateMedia({ colorScheme: 'light' })
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'sage')
    expectColour(await computed(page, '.ledger', 'background-color'), '#F8FAF5', 'Sage editor ground after reload')
  })

  test('a theme saved before there were palettes paints exactly as it did', async ({ page }) => {
    // What the previous build stored for someone who chose Dark. The system
    // is light, so dark can only come from that record.
    await page.addInitScript(() => {
      if (!sessionStorage.getItem('seeded')) {
        localStorage.setItem('jotcalc-theme-v4', '{"state":{"mode":"dark"},"version":0}')
        sessionStorage.setItem('seeded', '1')
      }
    })
    await page.emulateMedia({ colorScheme: 'light' })
    await page.goto('/')
    await expect(page.locator('html')).toHaveAttribute('data-theme', 'dark')
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'dusk')
    const names = Object.keys(HANDOFF_TOKENS.dark)
    expect(names).toHaveLength(30)
    const resolved = await resolveTokens(page, names)
    for (const name of names) expectColour(resolved[name], HANDOFF_TOKENS.dark[name], `kept dark ${name}`)

    await openSettings(page)
    await expect(page.getByRole('group', { name: 'Theme', exact: true }).getByRole('button', { name: 'Dark' })).toHaveAttribute(
      'aria-pressed',
      'true',
    )
    await expect(
      page.getByRole('group', { name: 'Dark theme' }).getByRole('button', { name: 'Dusk' }),
    ).toHaveAttribute('aria-pressed', 'true')
  })

  test('Light and Dark show only their own row of themes; Auto shows both', async ({ page }) => {
    await page.emulateMedia({ colorScheme: 'dark' })
    await page.goto('/')
    await openSettings(page)
    const theme = page.getByRole('group', { name: 'Theme', exact: true })
    const lightThemes = page.getByRole('group', { name: 'Light theme' })
    const darkThemes = page.getByRole('group', { name: 'Dark theme' })
    await expect(lightThemes).toBeVisible()
    await expect(darkThemes).toBeVisible()

    await theme.getByRole('button', { name: 'Light' }).click()
    await expect(lightThemes).toBeVisible()
    await expect(darkThemes).toHaveCount(0)
    await lightThemes.getByRole('button', { name: 'Plum' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'plum')

    await theme.getByRole('button', { name: 'Dark' }).click()
    await expect(darkThemes).toBeVisible()
    await expect(lightThemes).toHaveCount(0)
    await darkThemes.getByRole('button', { name: 'Ember' }).click()
    await expect(page.locator('html')).toHaveAttribute('data-palette', 'ember')
    expect(await themeColorMetas(page)).toEqual(['#1F1B17', '#1F1B17'])
  })
})
