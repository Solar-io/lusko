import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { describe, expect, it } from 'vitest'
import { DARK_THEMES, LIGHT_THEMES, THEMES } from '../../src/lib/themes'

/**
 * The ten palettes in src/index.css, read straight from the stylesheet, held
 * to the rules its header documents: every palette sets every token, keeps
 * its mode's structure, and clears the contrast floors. Thresholds and names
 * are written out here; the colours under test come from the stylesheet.
 */

const css = readFileSync(resolve(__dirname, '../../src/index.css'), 'utf8')

/** Palette id -> its token declarations (plus color-scheme). */
function paletteBlocks(): Map<string, Record<string, string>> {
  const blocks = new Map<string, Record<string, string>>()
  const selectors: [string, RegExp][] = [
    ['honey', /^\[data-theme="light"\] \{$/m],
    ['dusk', /^\[data-theme="dark"\] \{$/m],
  ]
  for (const match of css.matchAll(/^\[data-theme\]\[data-palette="([a-z]+)"\] \{$/gm)) {
    selectors.push([match[1], new RegExp(`^\\[data-theme\\]\\[data-palette="${match[1]}"\\] \\{$`, 'm')])
  }
  for (const [id, selector] of selectors) {
    const start = css.search(selector)
    expect(start, id).toBeGreaterThan(-1)
    const body = css.slice(css.indexOf('{', start) + 1, css.indexOf('}', start))
    const tokens: Record<string, string> = {}
    for (const declaration of body.matchAll(/^\s*(--[a-z-]+|color-scheme):\s*([^;]+);/gm)) {
      tokens[declaration[1]] = declaration[2].trim()
    }
    blocks.set(id, tokens)
  }
  return blocks
}

type RGBA = [number, number, number, number]

function parse(colour: string): RGBA {
  const hex = /^#([0-9a-f]{2})([0-9a-f]{2})([0-9a-f]{2})$/i.exec(colour)
  if (hex) return [parseInt(hex[1], 16), parseInt(hex[2], 16), parseInt(hex[3], 16), 1]
  const fn = /^rgba\(([^)]+)\)$/.exec(colour)
  if (!fn) throw new Error(`not a colour: ${colour}`)
  const [r, g, b, a] = fn[1].split(',').map((part) => Number(part.trim()))
  return [r, g, b, a]
}

/** `top` painted over an opaque `base`. */
function over(top: string, base: string): RGBA {
  const [r, g, b, a] = parse(top)
  const [R, G, B] = parse(base)
  return [r * a + R * (1 - a), g * a + G * (1 - a), b * a + B * (1 - a), 1]
}

function luminance([r, g, b]: RGBA): number {
  const linear = (v: number) => {
    const c = v / 255
    return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  }
  return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
}

/** WCAG contrast ratio of two colours (strings are parsed, RGBA used as is). */
function contrast(a: string | RGBA, b: string | RGBA): number {
  const [x, y] = [a, b].map((c) => luminance(typeof c === 'string' ? parse(c) : c)).sort((p, q) => q - p)
  return (x + 0.05) / (y + 0.05)
}

const TOKENS = [
  '--bg-shell',
  '--bg-editor',
  '--bg-panel',
  '--bg-summary',
  '--bg-dialog',
  '--bg-popover',
  '--bg-selected-row',
  '--bg-pressed',
  '--divider',
  '--border',
  '--border-strong',
  '--ink',
  '--ink-soft',
  '--muted',
  '--faint',
  '--accent',
  '--accent-text',
  '--accent-tint',
  '--accent-border',
  '--row-current',
  '--selection',
  '--variable',
  '--unit',
  '--section',
  '--error',
  '--status-ok',
  '--btn-primary-bg',
  '--btn-primary-fg',
  '--key-num',
  '--key-op',
  '--scrim',
  '--shadow',
]

const SURFACES = [
  '--bg-shell',
  '--bg-editor',
  '--bg-panel',
  '--bg-summary',
  '--bg-dialog',
  '--bg-popover',
  '--bg-selected-row',
  '--bg-pressed',
]

const LIGHT_IDS = ['honey', 'sage', 'harbor', 'clay', 'plum']
const DARK_IDS = ['dusk', 'ember', 'moss', 'fjord', 'graphite']

const blocks = paletteBlocks()

/** Every palette, with a failure message naming it and the pair at fault. */
function eachPalette(check: (id: string, t: Record<string, string>) => void) {
  expect(blocks.size).toBe(10)
  for (const [id, tokens] of blocks) check(id, tokens)
}

describe('theme palettes in src/index.css', () => {
  it('has exactly the ten palettes, five light and five dark, named as in Settings', () => {
    expect([...blocks.keys()].sort()).toEqual([...LIGHT_IDS, ...DARK_IDS].sort())
    expect(LIGHT_THEMES.map((theme) => [theme.id, theme.name])).toEqual([
      ['honey', 'Honey'],
      ['sage', 'Sage'],
      ['harbor', 'Harbor'],
      ['clay', 'Clay'],
      ['plum', 'Plum'],
    ])
    expect(DARK_THEMES.map((theme) => [theme.id, theme.name])).toEqual([
      ['dusk', 'Dusk'],
      ['ember', 'Ember'],
      ['moss', 'Moss'],
      ['fjord', 'Fjord'],
      ['graphite', 'Graphite'],
    ])
  })

  it('every palette sets all 32 tokens and the colour scheme of its mode', () => {
    expect(TOKENS).toHaveLength(32)
    eachPalette((id, t) => {
      expect(Object.keys(t).filter((name) => name !== 'color-scheme').sort(), id).toEqual([...TOKENS].sort())
      expect(t['color-scheme'], id).toBe(LIGHT_IDS.includes(id) ? 'light' : 'dark')
      expect(THEMES[id as keyof typeof THEMES].kind, id).toBe(t['color-scheme'])
    })
  })

  it("the catalogue's editor ground (the theme-color meta) is each palette's --bg-editor", () => {
    eachPalette((id, t) => {
      expect(THEMES[id as keyof typeof THEMES].ground, id).toBe(t['--bg-editor'])
    })
  })

  it('keeps the structure of its mode that mode-level rules rely on', () => {
    eachPalette((id, t) => {
      if (LIGHT_IDS.includes(id)) {
        expect([t['--bg-popover'], t['--bg-selected-row']], id).toEqual(['#FFFFFF', '#FFFFFF'])
        expect(t['--bg-pressed'], id).toBe(t['--bg-panel'])
        expect(t['--btn-primary-bg'], id).toBe(t['--ink'])
        expect(t['--border-strong'], id).toBe(t['--border'])
      } else {
        // Menus and suggestions step a focused row down to the editor ground
        // because the popover IS the pressed colour; lines there use --border.
        expect([t['--bg-selected-row'], t['--bg-pressed'], t['--divider']], id).toEqual([
          t['--bg-popover'],
          t['--bg-popover'],
          t['--bg-popover'],
        ])
        expect(t['--btn-primary-bg'], id).toBe(t['--accent'])
        expect(contrast(t['--border-strong'], t['--bg-pressed']), `${id} --border-strong`).toBeGreaterThan(
          contrast(t['--border'], t['--bg-pressed']),
        )
      }
    })
  })

  it('--ink, --ink-soft and --muted clear 4.5:1 on every surface', () => {
    eachPalette((id, t) => {
      for (const text of ['--ink', '--ink-soft', '--muted']) {
        for (const surface of SURFACES) {
          expect(contrast(t[text], t[surface]), `${id} ${text} on ${surface}`).toBeGreaterThanOrEqual(4.5)
        }
      }
      for (const key of ['--key-num', '--key-op']) {
        expect(contrast(t['--ink'], t[key]), `${id} --ink on ${key}`).toBeGreaterThanOrEqual(4.5)
      }
    })
  })

  it('--faint clears 4.5:1 on the editor ground (Dusk, the original dark, 4.4:1)', () => {
    eachPalette((id, t) => {
      const floor = id === 'dusk' ? 4.4 : 4.5
      expect(contrast(t['--faint'], t['--bg-editor']), `${id} --faint`).toBeGreaterThanOrEqual(floor)
    })
  })

  it('accent text and syntax colours clear 4.5:1 where they are read', () => {
    eachPalette((id, t) => {
      const grounds: [string, string | RGBA][] = [
        ['editor', t['--bg-editor']],
        ['current row', over(t['--row-current'], t['--bg-editor'])],
        ['panel', t['--bg-panel']],
        ['summary', t['--bg-summary']],
        ['dialog', t['--bg-dialog']],
        ['popover', t['--bg-popover']],
      ]
      for (const text of ['--accent-text', '--variable', '--unit', '--section', '--error']) {
        for (const [label, ground] of grounds) {
          expect(contrast(t[text], ground), `${id} ${text} on ${label}`).toBeGreaterThanOrEqual(4.5)
        }
      }
      // New sheet button and pressed pills: accent text on the accent tint.
      for (const base of ['--bg-panel', '--bg-dialog']) {
        const tinted = over(t['--accent-tint'], t[base])
        expect(contrast(t['--accent-text'], tinted), `${id} --accent-text on tint over ${base}`).toBeGreaterThanOrEqual(4.5)
      }
      expect(contrast(t['--btn-primary-fg'], t['--btn-primary-bg']), `${id} primary button`).toBeGreaterThanOrEqual(4.5)
    })
  })

  it('the new palettes keep their accent mark at 3:1 on the editor ground (Honey is 2.1:1 by design)', () => {
    eachPalette((id, t) => {
      if (id === 'honey') return
      expect(contrast(t['--accent'], t['--bg-editor']), `${id} --accent`).toBeGreaterThanOrEqual(3)
    })
  })
})
