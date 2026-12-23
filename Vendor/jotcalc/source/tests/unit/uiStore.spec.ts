import { beforeEach, describe, expect, it, vi } from 'vitest'

/**
 * uiStore persists { sidebarHidden, summaryOpen } under 'jotcalc-ui-v1' and
 * nothing else. The store is re-imported per test so each one hydrates from
 * the storage it installed.
 */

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

async function importUiStore() {
  return import('../../src/state/uiStore')
}

beforeEach(() => {
  vi.resetModules()
  vi.unstubAllGlobals()
})

describe('useUiStore', () => {
  it('starts with the sidebar shown, the summary open and no overlay', async () => {
    installLocalStorage()
    const { useUiStore } = await importUiStore()
    const state = useUiStore.getState()
    expect(state.sidebarHidden).toBe(false)
    expect(state.summaryOpen).toBe(true)
    expect(state.overlay).toBeNull()
    expect(state.settingsSection).toBeNull()
    expect(state.mobileView).toBe('editor')
    expect(state.keypadMode).toBe('keypad')
  })

  it('persists sidebarHidden and summaryOpen and nothing else', async () => {
    const storage = installLocalStorage()
    const first = await importUiStore()

    first.useUiStore.getState().toggleSidebar()
    first.useUiStore.getState().toggleSummary()
    first.useUiStore.getState().openOverlay('settings', 'shortcuts')
    first.useUiStore.getState().setMobileView('sheets')
    first.useUiStore.getState().setKeypadMode('system')

    const raw = storage.getItem('jotcalc-ui-v1')
    expect(raw).not.toBeNull()
    expect(JSON.parse(raw ?? '{}').state).toEqual({ sidebarHidden: true, summaryOpen: false })

    // A fresh module instance (a reload) restores the two and resets the rest.
    vi.resetModules()
    const second = await importUiStore()
    const state = second.useUiStore.getState()
    expect(state.sidebarHidden).toBe(true)
    expect(state.summaryOpen).toBe(false)
    expect(state.overlay).toBeNull()
    expect(state.settingsSection).toBeNull()
    expect(state.mobileView).toBe('editor')
    expect(state.keypadMode).toBe('keypad')
  })

  it('opening one overlay replaces another', async () => {
    installLocalStorage()
    const { useUiStore } = await importUiStore()

    useUiStore.getState().openOverlay('settings', 'shortcuts')
    expect(useUiStore.getState().overlay).toBe('settings')
    expect(useUiStore.getState().settingsSection).toBe('shortcuts')

    useUiStore.getState().openOverlay('palette')
    expect(useUiStore.getState().overlay).toBe('palette')
    expect(useUiStore.getState().settingsSection).toBeNull()

    useUiStore.getState().closeOverlay()
    expect(useUiStore.getState().overlay).toBeNull()
  })

  it('ignores a corrupt stored value and works with no storage at all', async () => {
    const storage = installLocalStorage()
    storage.setItem('jotcalc-ui-v1', JSON.stringify({ state: { sidebarHidden: 'yes', summaryOpen: 3 }, version: 0 }))
    const corrupt = await importUiStore()
    expect(corrupt.useUiStore.getState().sidebarHidden).toBe(false)
    expect(corrupt.useUiStore.getState().summaryOpen).toBe(true)

    vi.resetModules()
    vi.unstubAllGlobals()
    const bare = await importUiStore()
    expect(() => bare.useUiStore.getState().toggleSidebar()).not.toThrow()
    expect(bare.useUiStore.getState().sidebarHidden).toBe(true)
  })

  it('summaryVisible: open and non-empty; an empty sheet hides it without changing the preference', async () => {
    const { summaryVisible } = await importUiStore()
    expect(summaryVisible(true, '# Kitchen\npermit = $340')).toBe(true)
    expect(summaryVisible(true, '')).toBe(false)
    expect(summaryVisible(true, '  \n ')).toBe(false)
    expect(summaryVisible(false, '# Kitchen')).toBe(false)
  })
})
