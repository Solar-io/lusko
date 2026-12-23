import { describe, it, expect, beforeEach, vi } from 'vitest'

/**
 * Theme store: Light / Dark / Auto, plus the chosen light and dark palettes.
 * `mode`, `lightTheme` and `darkTheme` persist, under 'jotcalc-theme-v4';
 * `resolved` and `palette` are what is painted (`<html data-theme>`,
 * `<html data-palette>` and both theme-color metas). The store bootstraps at module scope (migration,
 * hydration, the prefers-color-scheme listener, first paint), so each test
 * resets modules and imports fresh under a controlled matchMedia fake.
 *
 * Every expected value below is written out by hand from the design handoff
 * (docs/design_handoff_2026-09-30/README.md), never read from the module
 * under test, so a changed constant fails here.
 */

/** This vitest jsdom build exposes NO localStorage: stub an in-memory one. */
function installLocalStorage(): Storage {
  const map = new Map<string, string>()
  const storage: Storage = {
    get length() {
      return map.size
    },
    clear: () => map.clear(),
    getItem: (key) => map.get(key) ?? null,
    key: (index) => Array.from(map.keys())[index] ?? null,
    removeItem: (key) => map.delete(key),
    setItem: (key, value) => map.set(key, String(value)),
  }
  vi.stubGlobal('localStorage', storage)
  return storage
}

type ChangeListener = (event: MediaQueryListEvent) => void

/**
 * A MediaQueryList that can really fire `change`. It answers only the
 * dark-scheme query, so a store asking a different question reads `false`.
 */
function installMatchMedia(initiallyDark: boolean) {
  const DARK = '(prefers-color-scheme: dark)'
  const listeners = new Set<ChangeListener>()
  let dark = initiallyDark
  vi.stubGlobal('matchMedia', (query: string): MediaQueryList => {
    const isDarkQuery = query === DARK
    return {
      get matches() {
        return isDarkQuery && dark
      },
      media: query,
      onchange: null,
      addListener: (listener: ChangeListener) => void (isDarkQuery && listeners.add(listener)),
      removeListener: (listener: ChangeListener) => void listeners.delete(listener),
      addEventListener: (type: string, listener: ChangeListener) =>
        void (isDarkQuery && type === 'change' && listeners.add(listener)),
      removeEventListener: (_type: string, listener: ChangeListener) => void listeners.delete(listener),
      dispatchEvent: () => true,
    } as unknown as MediaQueryList
  })
  return {
    /** Flip the system scheme and notify every registered listener. */
    setSystemDark(next: boolean) {
      dark = next
      listeners.forEach((listener) => listener({ matches: next, media: DARK } as MediaQueryListEvent))
    },
    listenerCount: () => listeners.size,
  }
}

async function importThemeStore() {
  return import('../../src/state/themeStore')
}

function addThemeColorMetas() {
  for (const media of ['(prefers-color-scheme: light)', '(prefers-color-scheme: dark)']) {
    const meta = document.createElement('meta')
    meta.name = 'theme-color'
    meta.media = media
    meta.content = '#000000'
    document.head.appendChild(meta)
  }
}

function metaContents(): string[] {
  return Array.from(document.head.querySelectorAll<HTMLMetaElement>('meta[name="theme-color"]')).map(
    (meta) => meta.content,
  )
}

const dataTheme = () => document.documentElement.dataset.theme
const dataPalette = () => document.documentElement.dataset.palette

function seedV3(mode: string, accent = 'lavender') {
  localStorage.setItem('jotcalc-theme-v3', JSON.stringify({ state: { mode, accent }, version: 0 }))
}

function seedV2(mode: string) {
  localStorage.setItem('jotcalc-theme-v2', JSON.stringify({ state: { mode }, version: 0 }))
}

function seedV4(mode: string, palettes: Record<string, string> = {}) {
  localStorage.setItem('jotcalc-theme-v4', JSON.stringify({ state: { mode, ...palettes }, version: 0 }))
}

beforeEach(() => {
  // Fresh module registry so every import re-runs the store's module-scope
  // bootstrap (migration, hydration, listener, first paint).
  vi.resetModules()
  vi.unstubAllGlobals()
  document.documentElement.removeAttribute('data-theme')
  document.documentElement.removeAttribute('data-palette')
  document.documentElement.removeAttribute('style')
  document.head.querySelectorAll('meta[name="theme-color"]').forEach((meta) => meta.remove())
  addThemeColorMetas()
})

describe('useThemeStore (light / dark / auto)', () => {
  it('defaults to auto and resolves against prefers-color-scheme', async () => {
    installLocalStorage()
    installMatchMedia(true)
    const onDarkSystem = await importThemeStore()
    expect(onDarkSystem.useThemeStore.getState().mode).toBe('auto')
    expect(onDarkSystem.useThemeStore.getState().resolved).toBe('dark')
    expect(dataTheme()).toBe('dark')

    vi.resetModules()
    installMatchMedia(false)
    const onLightSystem = await importThemeStore()
    expect(onLightSystem.useThemeStore.getState().mode).toBe('auto')
    expect(onLightSystem.useThemeStore.getState().resolved).toBe('light')
    expect(dataTheme()).toBe('light')
  })

  it("setMode('auto') resolves against the system at the moment it is chosen", async () => {
    installLocalStorage()
    installMatchMedia(true)
    const { useThemeStore } = await importThemeStore()

    useThemeStore.getState().setMode('light')
    expect(useThemeStore.getState().resolved).toBe('light')
    expect(dataTheme()).toBe('light')

    useThemeStore.getState().setMode('auto')
    expect(useThemeStore.getState().mode).toBe('auto')
    expect(useThemeStore.getState().resolved).toBe('dark')
    expect(dataTheme()).toBe('dark')
  })

  it('sets data-theme and both theme-color metas to the resolved ground', async () => {
    installLocalStorage()
    installMatchMedia(false)
    const { useThemeStore } = await importThemeStore()

    useThemeStore.getState().setMode('dark')
    expect(dataTheme()).toBe('dark')
    expect(metaContents()).toEqual(['#1E1E2E', '#1E1E2E'])

    useThemeStore.getState().setMode('light')
    expect(dataTheme()).toBe('light')
    expect(metaContents()).toEqual(['#FDFCF9', '#FDFCF9'])
  })

  it('applies no inline --accent properties', async () => {
    installLocalStorage()
    installMatchMedia(true)
    const { useThemeStore } = await importThemeStore()
    useThemeStore.getState().setMode('light')
    useThemeStore.getState().setMode('dark')
    useThemeStore.getState().setMode('auto')

    const style = document.documentElement.style
    const retired = [
      '--accent',
      '--accent-bright',
      '--accent-text',
      '--accent-tint',
      '--accent-tint-hover',
      '--accent-border',
      '--accent-border-bright',
    ]
    expect(retired).toHaveLength(7)
    for (const property of retired) {
      expect(style.getPropertyValue(property)).toBe('')
    }
    expect(document.documentElement.getAttribute('style') ?? '').not.toContain('--accent')
  })

  describe('persistence', () => {
    it('persists the mode and both palettes, under jotcalc-theme-v4', async () => {
      const storage = installLocalStorage()
      installMatchMedia(false)
      const { useThemeStore } = await importThemeStore()
      useThemeStore.getState().setMode('dark')

      expect(storage.getItem('jotcalc-theme-v4')).toBe(
        '{"state":{"mode":"dark","lightTheme":"honey","darkTheme":"dusk"},"version":0}',
      )
      expect(storage.getItem('jotcalc-theme-v3')).toBeNull()
    })

    it('rehydrates a persisted mode on a fresh import', async () => {
      installLocalStorage()
      installMatchMedia(true)
      const first = await importThemeStore()
      first.useThemeStore.getState().setMode('light')
      vi.resetModules()

      const second = await importThemeStore()
      expect(second.useThemeStore.getState().mode).toBe('light')
      expect(second.useThemeStore.getState().resolved).toBe('light')
      expect(dataTheme()).toBe('light')
    })

    it('ignores an invalid persisted v4 mode', async () => {
      installLocalStorage()
      installMatchMedia(true)
      seedV4('mocha')
      const { useThemeStore } = await importThemeStore()

      expect(useThemeStore.getState().mode).toBe('auto')
      expect(useThemeStore.getState().resolved).toBe('dark')
      expect(dataTheme()).toBe('dark')
    })

    it('never throws when storage access fails (runs unpersisted)', async () => {
      // Accessing localStorage at all throws in this stub.
      vi.stubGlobal(
        'localStorage',
        (() => {
          throw new Error('SecurityError')
        }) as unknown as Storage,
      )
      installMatchMedia(true)

      // Module scope runs the migration against the throwing adapter: if the
      // adapter were not never-throwing, this import itself would reject.
      const store = await importThemeStore()

      expect(() => store.useThemeStore.getState().setMode('light')).not.toThrow()
      expect(store.useThemeStore.getState().mode).toBe('light')
      expect(dataTheme()).toBe('light')
    })
  })

  describe('migration from v3 and v2', () => {
    it('migrates v3 latte to light', async () => {
      const storage = installLocalStorage()
      installMatchMedia(true) // a dark system, so light can only come from the migration
      seedV3('latte')
      const { useThemeStore } = await importThemeStore()

      expect(useThemeStore.getState().mode).toBe('light')
      expect(useThemeStore.getState().resolved).toBe('light')
      expect(dataTheme()).toBe('light')
      expect(dataPalette()).toBe('honey')
      expect(storage.getItem('jotcalc-theme-v4')).toBe('{"state":{"mode":"light"},"version":0}')
    })

    it('migrates v3 frappe, macchiato and mocha to dark', async () => {
      const flavours = ['frappe', 'macchiato', 'mocha']
      expect(flavours).toHaveLength(3)
      for (const flavour of flavours) {
        vi.resetModules()
        const storage = installLocalStorage()
        installMatchMedia(false) // a light system, so dark can only come from the migration
        seedV3(flavour)
        const { useThemeStore } = await importThemeStore()

        expect(useThemeStore.getState().mode, flavour).toBe('dark')
        expect(useThemeStore.getState().resolved, flavour).toBe('dark')
        expect(dataTheme(), flavour).toBe('dark')
        expect(dataPalette(), flavour).toBe('dusk')
        expect(storage.getItem('jotcalc-theme-v4'), flavour).toBe('{"state":{"mode":"dark"},"version":0}')
      }
    })

    it('drops the stored accent and removes the v3 key', async () => {
      const storage = installLocalStorage()
      installMatchMedia(false)
      seedV3('mocha', 'peach')
      const { useThemeStore } = await importThemeStore()

      expect(storage.getItem('jotcalc-theme-v3')).toBeNull()
      expect(storage.getItem('jotcalc-theme-v4')).toBe('{"state":{"mode":"dark"},"version":0}')
      expect(Object.keys(useThemeStore.getState()).sort()).toEqual([
        'darkTheme',
        'lightTheme',
        'mode',
        'palette',
        'resolved',
        'setDarkTheme',
        'setLightTheme',
        'setMode',
      ])
    })

    it('passes v2 light, dark and auto straight through', async () => {
      // The system is dark throughout, so a v2 `auto` that was resolved
      // instead of kept would come back as `dark`.
      const cases = [
        { v2: 'light', mode: 'light', resolved: 'light' },
        { v2: 'dark', mode: 'dark', resolved: 'dark' },
        { v2: 'auto', mode: 'auto', resolved: 'dark' },
      ]
      expect(cases).toHaveLength(3)
      for (const { v2, mode, resolved } of cases) {
        vi.resetModules()
        const storage = installLocalStorage()
        installMatchMedia(true)
        seedV2(v2)
        const { useThemeStore } = await importThemeStore()

        expect(useThemeStore.getState().mode, v2).toBe(mode)
        expect(useThemeStore.getState().resolved, v2).toBe(resolved)
        expect(dataPalette(), v2).toBe(resolved === 'dark' ? 'dusk' : 'honey')
        expect(storage.getItem('jotcalc-theme-v2'), v2).toBeNull()
        expect(storage.getItem('jotcalc-theme-v4'), v2).toBe(`{"state":{"mode":"${mode}"},"version":0}`)
      }
    })

    it('leaves an existing v4 choice alone when an old key is still present', async () => {
      installLocalStorage()
      installMatchMedia(true)
      seedV4('light')
      seedV3('mocha')
      const { useThemeStore } = await importThemeStore()

      expect(useThemeStore.getState().mode).toBe('light')
      expect(dataTheme()).toBe('light')
    })

    it('migrateStoredTheme: v3 wins over v2, and anything unreadable is auto', async () => {
      installLocalStorage()
      installMatchMedia(false)
      const { migrateStoredTheme } = await importThemeStore()
      const blob = (mode: unknown) => JSON.stringify({ state: { mode }, version: 0 })

      expect(migrateStoredTheme(null, null)).toBe('auto')
      expect(migrateStoredTheme(blob('latte'), blob('dark'))).toBe('light')
      expect(migrateStoredTheme(blob('mocha'), blob('light'))).toBe('dark')
      // An unknown v3 flavour falls through to a readable v2 value.
      expect(migrateStoredTheme(blob('midnight'), blob('dark'))).toBe('dark')
      expect(migrateStoredTheme(null, blob('neon-cowboy'))).toBe('auto')
      expect(migrateStoredTheme('not json', '{"state":')).toBe('auto')
      expect(migrateStoredTheme('null', '42')).toBe('auto')
    })
  })

  describe('auto tracks the system', () => {
    it('auto follows a live prefers-color-scheme change', async () => {
      installLocalStorage()
      const system = installMatchMedia(false)
      const { useThemeStore } = await importThemeStore()
      expect(useThemeStore.getState().mode).toBe('auto')
      expect(dataTheme()).toBe('light')

      system.setSystemDark(true)
      expect(useThemeStore.getState().mode).toBe('auto')
      expect(useThemeStore.getState().resolved).toBe('dark')
      expect(dataTheme()).toBe('dark')
      expect(metaContents()).toEqual(['#1E1E2E', '#1E1E2E'])

      system.setSystemDark(false)
      expect(useThemeStore.getState().resolved).toBe('light')
      expect(dataTheme()).toBe('light')
      expect(metaContents()).toEqual(['#FDFCF9', '#FDFCF9'])
    })

    it('an explicit mode ignores prefers-color-scheme changes', async () => {
      installLocalStorage()
      const system = installMatchMedia(false)
      const { useThemeStore } = await importThemeStore()
      // The listener exists, so what follows is the guard at work and not a
      // fake that never calls anything.
      expect(system.listenerCount()).toBe(1)

      useThemeStore.getState().setMode('light')
      system.setSystemDark(true)
      expect(useThemeStore.getState().mode).toBe('light')
      expect(useThemeStore.getState().resolved).toBe('light')
      expect(dataTheme()).toBe('light')
      expect(metaContents()).toEqual(['#FDFCF9', '#FDFCF9'])

      useThemeStore.getState().setMode('dark')
      system.setSystemDark(false)
      expect(useThemeStore.getState().resolved).toBe('dark')
      expect(dataTheme()).toBe('dark')
    })
  })

  describe('light and dark palettes', () => {
    it('defaults to Honey and Dusk, and paints data-palette with data-theme', async () => {
      installLocalStorage()
      installMatchMedia(true)
      const { useThemeStore } = await importThemeStore()

      expect(useThemeStore.getState().lightTheme).toBe('honey')
      expect(useThemeStore.getState().darkTheme).toBe('dusk')
      expect(useThemeStore.getState().palette).toBe('dusk')
      expect(dataTheme()).toBe('dark')
      expect(dataPalette()).toBe('dusk')
      expect(metaContents()).toEqual(['#1E1E2E', '#1E1E2E'])
    })

    it('a v4 record from before the palettes keeps Light, Dark or Auto on Honey and Dusk', async () => {
      // Each case: what that build stored, the system, and what it painted.
      const cases = [
        { mode: 'light', systemDark: true, theme: 'light', palette: 'honey', ground: '#FDFCF9' },
        { mode: 'dark', systemDark: false, theme: 'dark', palette: 'dusk', ground: '#1E1E2E' },
        { mode: 'auto', systemDark: true, theme: 'dark', palette: 'dusk', ground: '#1E1E2E' },
        { mode: 'auto', systemDark: false, theme: 'light', palette: 'honey', ground: '#FDFCF9' },
      ]
      expect(cases).toHaveLength(4)
      for (const { mode, systemDark, theme, palette, ground } of cases) {
        const label = `${mode} on a ${systemDark ? 'dark' : 'light'} system`
        vi.resetModules()
        const storage = installLocalStorage()
        installMatchMedia(systemDark)
        seedV4(mode)
        const { useThemeStore } = await importThemeStore()
        await Promise.resolve()

        const state = useThemeStore.getState()
        expect([state.mode, state.lightTheme, state.darkTheme], label).toEqual([mode, 'honey', 'dusk'])
        expect([dataTheme(), dataPalette()], label).toEqual([theme, palette])
        expect(metaContents(), label).toEqual([ground, ground])
        // Reading it back writes nothing: the old record stays as it was.
        expect(storage.getItem('jotcalc-theme-v4'), label).toBe(`{"state":{"mode":"${mode}"},"version":0}`)
      }
    })

    it('Auto moves between the chosen light and dark palettes with the system', async () => {
      installLocalStorage()
      const system = installMatchMedia(false)
      const { useThemeStore } = await importThemeStore()
      useThemeStore.getState().setLightTheme('clay')
      useThemeStore.getState().setDarkTheme('moss')
      expect(useThemeStore.getState().mode).toBe('auto')
      expect([dataTheme(), dataPalette()]).toEqual(['light', 'clay'])
      expect(metaContents()).toEqual(['#FDF9F6', '#FDF9F6'])

      system.setSystemDark(true)
      expect(useThemeStore.getState().resolved).toBe('dark')
      expect(useThemeStore.getState().palette).toBe('moss')
      expect([dataTheme(), dataPalette()]).toEqual(['dark', 'moss'])
      expect(metaContents()).toEqual(['#18201C', '#18201C'])

      system.setSystemDark(false)
      expect(useThemeStore.getState().palette).toBe('clay')
      expect([dataTheme(), dataPalette()]).toEqual(['light', 'clay'])
      expect(metaContents()).toEqual(['#FDF9F6', '#FDF9F6'])
    })

    it('choosing the palette of the other mode is kept for later and paints nothing now', async () => {
      installLocalStorage()
      installMatchMedia(false)
      const { useThemeStore } = await importThemeStore()
      useThemeStore.getState().setMode('dark')
      useThemeStore.getState().setDarkTheme('fjord')
      expect(dataPalette()).toBe('fjord')

      useThemeStore.getState().setLightTheme('harbor')
      expect(useThemeStore.getState().lightTheme).toBe('harbor')
      expect([dataTheme(), dataPalette()]).toEqual(['dark', 'fjord'])

      useThemeStore.getState().setMode('light')
      expect([dataTheme(), dataPalette()]).toEqual(['light', 'harbor'])
      expect(metaContents()).toEqual(['#FAFBFC', '#FAFBFC'])
    })

    it('both palettes persist and come back on a fresh import', async () => {
      const storage = installLocalStorage()
      installMatchMedia(true)
      const first = await importThemeStore()
      first.useThemeStore.getState().setLightTheme('sage')
      first.useThemeStore.getState().setDarkTheme('graphite')
      expect(storage.getItem('jotcalc-theme-v4')).toBe(
        '{"state":{"mode":"auto","lightTheme":"sage","darkTheme":"graphite"},"version":0}',
      )
      vi.resetModules()

      const second = await importThemeStore()
      await Promise.resolve()
      const state = second.useThemeStore.getState()
      expect([state.mode, state.lightTheme, state.darkTheme, state.palette]).toEqual([
        'auto',
        'sage',
        'graphite',
        'graphite',
      ])
      expect([dataTheme(), dataPalette()]).toEqual(['dark', 'graphite'])
    })

    it('an unknown or wrong-mode stored palette falls back on its own', async () => {
      installLocalStorage()
      installMatchMedia(false)
      // 'fjord' is a dark palette, so it cannot be the light one.
      seedV4('light', { lightTheme: 'fjord', darkTheme: 'ember' })
      const { useThemeStore } = await importThemeStore()

      const state = useThemeStore.getState()
      expect([state.mode, state.lightTheme, state.darkTheme]).toEqual(['light', 'honey', 'ember'])
      expect(dataPalette()).toBe('honey')
    })
  })
})
