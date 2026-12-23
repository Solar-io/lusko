import { create } from 'zustand'
import { createJSONStorage, persist } from 'zustand/middleware'
import type { StateStorage } from 'zustand/middleware'
import {
  DEFAULT_DARK_THEME,
  DEFAULT_LIGHT_THEME,
  isDarkThemeId,
  isLightThemeId,
  THEMES,
} from '../lib/themes'
import type { DarkThemeId, LightThemeId, ThemeId } from '../lib/themes'

/**
 * Theme: Light / Dark / Auto, plus which light palette and which dark palette.
 *
 * - `mode`, `lightTheme` and `darkTheme` are what the user chose; they are the
 *   only fields that persist (key 'jotcalc-theme-v4').
 * - `resolved` is the mode actually painted: `mode` itself, or, in Auto,
 *   whatever `prefers-color-scheme` says right now. `palette` is the chosen
 *   palette of that mode. One module-scope `change` listener keeps Auto live,
 *   so Auto moves between the two chosen palettes with the system.
 * - Application = `<html data-theme="light|dark" data-palette="<id>">` plus
 *   both theme-color metas set to that palette's editor ground. Every colour
 *   lives in the palette blocks of src/index.css; nothing is written inline.
 *
 * The two palettes were added to the existing v4 record rather than under a
 * new key. A v4 record from before them holds only `mode`; hydration fills in
 * Honey and Dusk, the palettes that build painted, so nothing changes for that
 * user until they choose. An older build reading the newer record still finds
 * its `mode` (a PWA can briefly run the previous build), and the persist
 * version stays 0 for the same reason.
 *
 * Earlier stores are migrated once, before the store is created:
 * 'jotcalc-theme-v3' ({ mode: flavour, accent }) and 'jotcalc-theme-v2'
 * ({ mode: light | dark | auto }). See `migrateStoredTheme`.
 */

export type ThemeMode = 'light' | 'dark' | 'auto'
export type ResolvedTheme = 'light' | 'dark'

const STORAGE_KEY = 'jotcalc-theme-v4'
const V3_STORAGE_KEY = 'jotcalc-theme-v3'
const V2_STORAGE_KEY = 'jotcalc-theme-v2'
const DEFAULT_MODE: ThemeMode = 'auto'
const DARK_QUERY = '(prefers-color-scheme: dark)'

function isThemeMode(value: unknown): value is ThemeMode {
  return value === 'light' || value === 'dark' || value === 'auto'
}

/** The `state.mode` of a persisted zustand blob, or undefined when unreadable. */
function storedMode(raw: string | null): unknown {
  if (raw === null) return undefined
  try {
    return (JSON.parse(raw) as { state?: { mode?: unknown } } | null)?.state?.mode
  } catch {
    return undefined
  }
}

/**
 * Map what an older build persisted to a mode. Pure: takes the raw
 * localStorage strings of the v3 and v2 keys (null when absent).
 *
 * v3 wins when it holds a known flavour: latte -> light, the three dark
 * flavours -> dark. The v3 accent is discarded. Otherwise a v2 light / dark /
 * auto passes straight through. Anything else is Auto.
 */
export function migrateStoredTheme(v3Raw: string | null, v2Raw: string | null): ThemeMode {
  const flavour = storedMode(v3Raw)
  if (flavour === 'latte') return 'light'
  if (flavour === 'frappe' || flavour === 'macchiato' || flavour === 'mocha') return 'dark'
  const v2Mode = storedMode(v2Raw)
  if (isThemeMode(v2Mode)) return v2Mode
  return DEFAULT_MODE
}

function systemQuery(): MediaQueryList | null {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return null
  return window.matchMedia(DARK_QUERY)
}

function systemPrefersDark(): boolean {
  return systemQuery()?.matches === true
}

function resolveTheme(mode: ThemeMode, prefersDark: boolean): ResolvedTheme {
  if (mode === 'auto') return prefersDark ? 'dark' : 'light'
  return mode
}

type Choice = { mode: ThemeMode; lightTheme: LightThemeId; darkTheme: DarkThemeId }

/** What a choice paints with the system in a given scheme. */
function paintFor(choice: Choice, prefersDark: boolean): { resolved: ResolvedTheme; palette: ThemeId } {
  const resolved = resolveTheme(choice.mode, prefersDark)
  return { resolved, palette: resolved === 'dark' ? choice.darkTheme : choice.lightTheme }
}

/**
 * Paint a palette: the data-theme and data-palette attributes and both
 * theme-color metas. The palette names its own mode, so that is all it takes.
 */
export function applyThemeToDocument(palette: ThemeId): void {
  if (typeof document === 'undefined') return
  const { kind, ground } = THEMES[palette]
  const root = document.documentElement
  root.dataset.theme = kind
  root.dataset.palette = palette
  document
    .querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')
    .forEach((meta) => meta.setAttribute('content', ground))
}

export type ThemeState = Choice & {
  resolved: ResolvedTheme
  palette: ThemeId
  setMode: (mode: ThemeMode) => void
  setLightTheme: (id: LightThemeId) => void
  setDarkTheme: (id: DarkThemeId) => void
}

type PersistedThemeState = Choice

/** Synchronous, never-throwing localStorage read (null when unavailable). */
function storageGet(key: string): string | null {
  try {
    const value = localStorage.getItem(key)
    return typeof value === 'string' ? value : null
  } catch {
    return null
  }
}

/**
 * Storage adapter that never throws. Some sandboxed jsdom builds expose no
 * localStorage at all, and opaque-origin contexts can throw on access. When
 * storage is unavailable the theme simply runs unpersisted.
 */
const themeStorage: StateStorage = {
  getItem: (name) => storageGet(name),
  setItem: (name, value) => {
    try {
      localStorage.setItem(name, value)
    } catch {
      // Unpersisted is fine.
    }
  },
  removeItem: (name) => {
    try {
      localStorage.removeItem(name)
    } catch {
      // Unpersisted is fine.
    }
  },
}

/**
 * One-time migration off the v3 / v2 stores. Runs before the store is
 * created so zustand persist hydrates from the migrated value. A v4 value
 * that already exists is the user's newer choice and is left alone.
 */
function migrateLegacyTheme(): void {
  if (storageGet(STORAGE_KEY) !== null) return
  const v3Raw = storageGet(V3_STORAGE_KEY)
  const v2Raw = storageGet(V2_STORAGE_KEY)
  if (v3Raw === null && v2Raw === null) return
  const mode = migrateStoredTheme(v3Raw, v2Raw)
  themeStorage.setItem(STORAGE_KEY, JSON.stringify({ state: { mode }, version: 0 }))
  themeStorage.removeItem(V3_STORAGE_KEY)
  themeStorage.removeItem(V2_STORAGE_KEY)
}
migrateLegacyTheme()

const DEFAULT_CHOICE: Choice = {
  mode: DEFAULT_MODE,
  lightTheme: DEFAULT_LIGHT_THEME,
  darkTheme: DEFAULT_DARK_THEME,
}

export const useThemeStore = create<ThemeState>()(
  persist<ThemeState, [], [], PersistedThemeState>(
    (set, get) => {
      /** Store a changed choice and paint what it now resolves to. */
      const choose = (change: Partial<Choice>) => {
        const { mode, lightTheme, darkTheme } = { ...get(), ...change }
        const painted = paintFor({ mode, lightTheme, darkTheme }, systemPrefersDark())
        set({ ...change, ...painted })
        applyThemeToDocument(painted.palette)
      }
      return {
        ...DEFAULT_CHOICE,
        ...paintFor(DEFAULT_CHOICE, systemPrefersDark()),
        setMode: (mode) => choose({ mode }),
        setLightTheme: (lightTheme) => choose({ lightTheme }),
        setDarkTheme: (darkTheme) => choose({ darkTheme }),
      }
    },
    {
      name: STORAGE_KEY,
      storage: createJSONStorage(() => themeStorage),
      partialize: (state): PersistedThemeState => ({
        mode: state.mode,
        lightTheme: state.lightTheme,
        darkTheme: state.darkTheme,
      }),
      // Validate as part of hydration itself: hand-written storage can hold
      // anything, and a record from before the palettes holds only `mode`.
      // Each field falls back on its own, so one bad value costs only itself.
      // `resolved` and `palette` are never read from storage, always recomputed.
      merge: (persisted, current) => {
        const stored = persisted as Partial<Record<keyof PersistedThemeState, unknown>> | undefined
        const choice: Choice = {
          mode: isThemeMode(stored?.mode) ? stored.mode : current.mode,
          lightTheme: isLightThemeId(stored?.lightTheme) ? stored.lightTheme : current.lightTheme,
          darkTheme: isDarkThemeId(stored?.darkTheme) ? stored.darkTheme : current.darkTheme,
        }
        return { ...current, ...choice, ...paintFor(choice, systemPrefersDark()) }
      },
    },
  ),
)

// Auto tracks the system live, between the two chosen palettes. The listener
// is registered once and does nothing while an explicit Light or Dark is
// chosen.
function handleSystemChange(event: MediaQueryListEvent): void {
  const state = useThemeStore.getState()
  if (state.mode !== 'auto') return
  const painted = paintFor(state, event.matches)
  useThemeStore.setState(painted)
  applyThemeToDocument(painted.palette)
}

const query = systemQuery()
if (query) {
  if (typeof query.addEventListener === 'function') {
    query.addEventListener('change', handleSystemChange)
  } else if (typeof query.addListener === 'function') {
    // Safari before 14 only has the deprecated listener API.
    query.addListener(handleSystemChange)
  }
}

// Boot application: once immediately (pre-hydration paint), and once on the
// next microtask so a thenable hydration has merged the persisted state first.
if (typeof document !== 'undefined') {
  applyThemeToDocument(useThemeStore.getState().palette)
  queueMicrotask(() => applyThemeToDocument(useThemeStore.getState().palette))
}
