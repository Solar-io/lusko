/**
 * The theme catalogue: five light palettes and five dark ones. The colours
 * live in src/index.css (one block per palette, keyed on
 * `[data-palette="<id>"]`); this list holds what code needs: the id, the name
 * shown in Settings, which mode it belongs to, and its editor ground (the
 * theme-color meta, i.e. the phone's status bar).
 *
 * Honey and Dusk are the two palettes JotCalc had before there was a choice,
 * so they are the defaults: anyone who never picks keeps exactly those.
 * tests/unit/themePalettes.spec.ts checks every ground here against the
 * stylesheet.
 */

export const LIGHT_THEME_IDS = ['honey', 'sage', 'harbor', 'clay', 'plum'] as const
export const DARK_THEME_IDS = ['dusk', 'ember', 'moss', 'fjord', 'graphite'] as const

export type LightThemeId = (typeof LIGHT_THEME_IDS)[number]
export type DarkThemeId = (typeof DARK_THEME_IDS)[number]
export type ThemeId = LightThemeId | DarkThemeId
export type ThemeKind = 'light' | 'dark'

export type ThemeInfo = {
  id: ThemeId
  name: string
  kind: ThemeKind
  /** --bg-editor, written out: also the theme-color meta */
  ground: string
}

export const DEFAULT_LIGHT_THEME: LightThemeId = 'honey'
export const DEFAULT_DARK_THEME: DarkThemeId = 'dusk'

export const THEMES: Record<ThemeId, ThemeInfo> = {
  honey: { id: 'honey', name: 'Honey', kind: 'light', ground: '#FDFCF9' },
  sage: { id: 'sage', name: 'Sage', kind: 'light', ground: '#F8FAF5' },
  harbor: { id: 'harbor', name: 'Harbor', kind: 'light', ground: '#FAFBFC' },
  clay: { id: 'clay', name: 'Clay', kind: 'light', ground: '#FDF9F6' },
  plum: { id: 'plum', name: 'Plum', kind: 'light', ground: '#FBF9FB' },
  dusk: { id: 'dusk', name: 'Dusk', kind: 'dark', ground: '#1E1E2E' },
  ember: { id: 'ember', name: 'Ember', kind: 'dark', ground: '#1F1B17' },
  moss: { id: 'moss', name: 'Moss', kind: 'dark', ground: '#18201C' },
  fjord: { id: 'fjord', name: 'Fjord', kind: 'dark', ground: '#152029' },
  graphite: { id: 'graphite', name: 'Graphite', kind: 'dark', ground: '#1E1E1D' },
}

export const LIGHT_THEMES: readonly ThemeInfo[] = LIGHT_THEME_IDS.map((id) => THEMES[id])
export const DARK_THEMES: readonly ThemeInfo[] = DARK_THEME_IDS.map((id) => THEMES[id])

export function isLightThemeId(value: unknown): value is LightThemeId {
  return (LIGHT_THEME_IDS as readonly unknown[]).includes(value)
}

export function isDarkThemeId(value: unknown): value is DarkThemeId {
  return (DARK_THEME_IDS as readonly unknown[]).includes(value)
}
