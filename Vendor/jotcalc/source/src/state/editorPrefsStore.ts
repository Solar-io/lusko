import { create } from 'zustand'
import { createJSONStorage, persist } from 'zustand/middleware'
import type { StateStorage } from 'zustand/middleware'

/**
 * Editor typography preferences (Solar-io, 2026-09-06): typeface + text size for
 * the ledger, persisted under 'jotcalc-editor-prefs' as { font, size }.
 *
 * Application = CSS custom properties set inline on <html> (inline beats the
 * :root defaults in src/index.css, which mirror these defaults so the pre-JS
 * paint already matches), plus the `data-editor-font` attribute:
 *   --editor-font-family      one of the four stacks below
 *   --editor-font-size        `${size}px`
 *   --editor-row-height       round(size * 28 / 15) px
 *   --editor-font-size-phone  `${size - 1}px` (build plan 2.6)
 *   --editor-row-height-phone round((size - 1) * 32 / 14) px
 *   data-editor-font          serif | sans | mono | system
 *
 * The row-height derivation is the load-bearing part: the ledger's row
 * rhythm, textarea overlay, and caret geometry all read the var, so a size
 * change rescales the whole grid (15→28px, 17→32px, 20→37px) instead of
 * clipping taller glyphs.
 */

export type EditorFont = 'serif' | 'sans' | 'mono' | 'system'

const STORAGE_KEY = 'jotcalc-editor-prefs'

/** Row height at the default 15px size — the original ledger rhythm. */
export const EDITOR_ROW_HEIGHT_BASE = 28
/**
 * Phone rhythm (MobileEditor artboard): 14px text on 32px rows. Phone text is
 * one step smaller than the chosen size, so the default 15 reads as 14 there.
 */
const PHONE_FONT_BASE = 14
const PHONE_ROW_HEIGHT_BASE = 32
export const EDITOR_SIZE_DEFAULT = 15
export const EDITOR_SIZE_MIN = 12
export const EDITOR_SIZE_MAX = 20

export const EDITOR_FONT_STACKS: Record<EditorFont, string> = {
  serif: "ui-serif, Georgia, 'Times New Roman', serif",
  sans: "'IBM Plex Sans', ui-sans-serif, system-ui, sans-serif",
  mono: "'IBM Plex Mono', ui-monospace, SFMono-Regular, monospace",
  system: 'system-ui, -apple-system, sans-serif',
}

const EDITOR_FONTS: readonly EditorFont[] = ['serif', 'sans', 'mono', 'system']

function isEditorFont(value: unknown): value is EditorFont {
  return typeof value === 'string' && (EDITOR_FONTS as readonly string[]).includes(value)
}

function clampSize(size: number): number {
  if (!Number.isFinite(size)) return EDITOR_SIZE_DEFAULT
  return Math.min(EDITOR_SIZE_MAX, Math.max(EDITOR_SIZE_MIN, Math.round(size)))
}

/** Row height for a font size — keeps 15px at exactly the original 28px. */
export function rowHeightForSize(size: number): number {
  return Math.round((clampSize(size) * EDITOR_ROW_HEIGHT_BASE) / EDITOR_SIZE_DEFAULT)
}

/** Phone text size for a chosen size: one pixel smaller (15 -> 14). */
export function phoneFontSizeForSize(size: number): number {
  return clampSize(size) - 1
}

/**
 * Phone row height for a chosen size: the phone text size on the artboard's
 * 32px-at-14px rhythm (15 -> 14px text on 32px rows). Integer pixels, so rows
 * and textarea lines never drift apart.
 */
export function phoneRowHeightForSize(size: number): number {
  return Math.round((phoneFontSizeForSize(size) * PHONE_ROW_HEIGHT_BASE) / PHONE_FONT_BASE)
}

/**
 * Apply (font, size) to <html>: the three custom properties, plus
 * `data-editor-font`. The stylesheet keys the heading and `lineN` weights on
 * that attribute: a heavier weight has the same glyph advances only in the
 * monospace face, and anywhere else it would pull the rendered row away from
 * the textarea laid over it.
 */
export function applyEditorPrefsToDocument(font: EditorFont, size: number): void {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  root.style.setProperty('--editor-font-family', EDITOR_FONT_STACKS[font])
  root.style.setProperty('--editor-font-size', `${clampSize(size)}px`)
  root.style.setProperty('--editor-row-height', `${rowHeightForSize(size)}px`)
  // Read by the ledger under the phone media query (index.css).
  root.style.setProperty('--editor-font-size-phone', `${phoneFontSizeForSize(size)}px`)
  root.style.setProperty('--editor-row-height-phone', `${phoneRowHeightForSize(size)}px`)
  root.setAttribute('data-editor-font', font)
}

export type EditorPrefsState = {
  font: EditorFont
  size: number
  setFont: (font: EditorFont) => void
  setSize: (size: number) => void
}

type PersistedEditorPrefs = { font: EditorFont; size: number }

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
 * Storage adapter that never throws — the same contract as themeStore: this
 * vitest jsdom exposes no localStorage, and opaque origins can throw on
 * access. Unavailable storage means unpersisted prefs, never a crash.
 */
const editorPrefsStorage: StateStorage = {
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

export const useEditorPrefsStore = create<EditorPrefsState>()(
  persist<EditorPrefsState, [], [], PersistedEditorPrefs>(
    (set) => ({
      font: 'mono',
      size: EDITOR_SIZE_DEFAULT,
      setFont: (font) => {
        set({ font })
        applyEditorPrefsToDocument(font, useEditorPrefsStore.getState().size)
      },
      setSize: (size) => {
        const clamped = clampSize(size)
        set({ size: clamped })
        applyEditorPrefsToDocument(useEditorPrefsStore.getState().font, clamped)
      },
    }),
    {
      name: STORAGE_KEY,
      storage: createJSONStorage(() => editorPrefsStorage),
      partialize: (state): PersistedEditorPrefs => ({ font: state.font, size: state.size }),
      merge: (persisted, current) => {
        const stored = persisted as PersistedEditorPrefs | undefined
        const font = isEditorFont(stored?.font) ? stored.font : current.font
        const size =
          typeof stored?.size === 'number' && Number.isFinite(stored.size) ? clampSize(stored.size) : current.size
        return { ...current, font, size }
      },
    },
  ),
)

// Boot application: immediately (pre-hydration paint) and on the next
// microtask after persisted state has merged.
if (typeof document !== 'undefined') {
  const { font, size } = useEditorPrefsStore.getState()
  applyEditorPrefsToDocument(font, size)
  queueMicrotask(() => {
    const next = useEditorPrefsStore.getState()
    applyEditorPrefsToDocument(next.font, next.size)
  })
}
