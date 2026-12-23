import { describe, it, expect, beforeEach, vi } from 'vitest'

/**
 * Editor typography prefs: { font, size } persisted under
 * 'jotcalc-editor-prefs', applied as three inline custom properties on <html>
 * (--editor-font-family / --editor-font-size / --editor-row-height). Row
 * height scales as round(size * 28 / 15) — 12→22, 15→28, 17→32, 20→37.
 * Expected values below are hardcoded from that contract, not derived from
 * the module under test.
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

async function importEditorPrefs() {
  return import('../../src/state/editorPrefsStore')
}

beforeEach(() => {
  vi.resetModules()
  vi.unstubAllGlobals()
  document.documentElement.removeAttribute('style')
  document.documentElement.removeAttribute('data-editor-font')
})

describe('useEditorPrefsStore', () => {
  it('defaults to mono / 15 and applies 28px rows at boot', async () => {
    installLocalStorage()
    const { useEditorPrefsStore, EDITOR_FONT_STACKS } = await importEditorPrefs()

    const state = useEditorPrefsStore.getState()
    expect(state.font).toBe('mono')
    expect(state.size).toBe(15)

    const style = document.documentElement.style
    expect(style.getPropertyValue('--editor-font-family')).toBe(EDITOR_FONT_STACKS.mono)
    expect(style.getPropertyValue('--editor-font-size')).toBe('15px')
    expect(style.getPropertyValue('--editor-row-height')).toBe('28px')
  })

  it('setFont persists the choice and applies the stack', async () => {
    const storage = installLocalStorage()
    const { useEditorPrefsStore } = await importEditorPrefs()
    useEditorPrefsStore.getState().setFont('sans')

    expect(useEditorPrefsStore.getState().font).toBe('sans')
    expect(document.documentElement.style.getPropertyValue('--editor-font-family')).toBe(
      "'IBM Plex Sans', ui-sans-serif, system-ui, sans-serif",
    )
    const stored = JSON.parse(storage.getItem('jotcalc-editor-prefs') ?? '{}')
    expect(stored.state.font).toBe('sans')
    expect(stored.state.size).toBe(15)
  })

  it('data-editor-font on <html> names the typeface: mono at boot, then whatever is chosen', async () => {
    // The stylesheet gates heading and lineN weight on this attribute (a
    // heavier weight is advance-neutral only in the monospace face).
    installLocalStorage()
    const { useEditorPrefsStore } = await importEditorPrefs()
    expect(document.documentElement.getAttribute('data-editor-font')).toBe('mono')

    useEditorPrefsStore.getState().setFont('serif')
    expect(document.documentElement.getAttribute('data-editor-font')).toBe('serif')
    useEditorPrefsStore.getState().setFont('system')
    expect(document.documentElement.getAttribute('data-editor-font')).toBe('system')
    // A size change keeps it.
    useEditorPrefsStore.getState().setSize(18)
    expect(document.documentElement.getAttribute('data-editor-font')).toBe('system')
  })

  it('setSize applies font-size AND the scaled row height (15 -> 17 -> 32px)', async () => {
    installLocalStorage()
    const { useEditorPrefsStore } = await importEditorPrefs()
    useEditorPrefsStore.getState().setSize(17)

    const style = document.documentElement.style
    expect(style.getPropertyValue('--editor-font-size')).toBe('17px')
    expect(style.getPropertyValue('--editor-row-height')).toBe('32px')
    expect(useEditorPrefsStore.getState().size).toBe(17)
  })

  it('clamps the size to [12, 20] in both directions', async () => {
    installLocalStorage()
    const { useEditorPrefsStore } = await importEditorPrefs()

    useEditorPrefsStore.getState().setSize(11)
    expect(useEditorPrefsStore.getState().size).toBe(12)
    expect(document.documentElement.style.getPropertyValue('--editor-font-size')).toBe('12px')
    expect(document.documentElement.style.getPropertyValue('--editor-row-height')).toBe('22px')

    useEditorPrefsStore.getState().setSize(99)
    expect(useEditorPrefsStore.getState().size).toBe(20)
    expect(document.documentElement.style.getPropertyValue('--editor-font-size')).toBe('20px')
    expect(document.documentElement.style.getPropertyValue('--editor-row-height')).toBe('37px')
  })

  it('rowHeightForSize pins the scaling contract', async () => {
    const { rowHeightForSize } = await importEditorPrefs()
    expect(rowHeightForSize(12)).toBe(22)
    expect(rowHeightForSize(15)).toBe(28)
    expect(rowHeightForSize(16)).toBe(30)
    expect(rowHeightForSize(17)).toBe(32)
    expect(rowHeightForSize(20)).toBe(37)
  })

  it('phone vars: 15 -> 14px font and 32px rows', async () => {
    // Build plan 2.6: phone text is one size smaller, on the MobileEditor
    // artboard's 32px-at-14px rhythm, round((size - 1) * 32 / 14).
    installLocalStorage()
    const { useEditorPrefsStore, phoneRowHeightForSize } = await importEditorPrefs()
    const style = document.documentElement.style
    expect(style.getPropertyValue('--editor-font-size-phone')).toBe('14px')
    expect(style.getPropertyValue('--editor-row-height-phone')).toBe('32px')

    useEditorPrefsStore.getState().setSize(18)
    expect(style.getPropertyValue('--editor-font-size-phone')).toBe('17px')
    expect(style.getPropertyValue('--editor-row-height-phone')).toBe('39px')
    // The desktop pair is untouched by the phone pair.
    expect(style.getPropertyValue('--editor-font-size')).toBe('18px')
    expect(style.getPropertyValue('--editor-row-height')).toBe('34px')

    expect(phoneRowHeightForSize(12)).toBe(25)
    expect(phoneRowHeightForSize(15)).toBe(32)
    expect(phoneRowHeightForSize(20)).toBe(43)
  })

  it('rehydrates persisted prefs on a fresh import and rejects garbage', async () => {
    const storage = installLocalStorage()
    const first = await importEditorPrefs()
    first.useEditorPrefsStore.getState().setFont('serif')
    first.useEditorPrefsStore.getState().setSize(18)
    vi.resetModules()

    const second = await importEditorPrefs()
    expect(second.useEditorPrefsStore.getState().font).toBe('serif')
    expect(second.useEditorPrefsStore.getState().size).toBe(18)
    expect(document.documentElement.style.getPropertyValue('--editor-row-height')).toBe('34px')

    // Garbage persisted values fall back to the defaults, not NaN
    storage.setItem('jotcalc-editor-prefs', JSON.stringify({ state: { font: 'comic', size: 'big' }, version: 0 }))
    vi.resetModules()
    const third = await importEditorPrefs()
    expect(third.useEditorPrefsStore.getState().font).toBe('mono')
    expect(third.useEditorPrefsStore.getState().size).toBe(15)
  })

  it('never throws when storage access fails (runs unpersisted)', async () => {
    vi.stubGlobal(
      'localStorage',
      (() => {
        throw new Error('SecurityError')
      }) as unknown as Storage,
    )

    const store = await importEditorPrefs()
    expect(() => store.useEditorPrefsStore.getState().setFont('system')).not.toThrow()
    expect(() => store.useEditorPrefsStore.getState().setSize(16)).not.toThrow()
    expect(store.useEditorPrefsStore.getState().font).toBe('system')
    expect(store.useEditorPrefsStore.getState().size).toBe(16)
    expect(document.documentElement.style.getPropertyValue('--editor-row-height')).toBe('30px')
  })
})
