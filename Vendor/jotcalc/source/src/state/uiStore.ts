import { create } from 'zustand'
import { createJSONStorage, persist } from 'zustand/middleware'
import type { StateStorage } from 'zustand/middleware'

/**
 * Shell UI state (build plan 1.2). Only `sidebarHidden` and `summaryOpen`
 * persist, under 'jotcalc-ui-v1'. Everything else is per-session.
 *
 * `overlay` is one field rather than a boolean per dialog, so two modals can
 * never be open at once: opening one replaces the other.
 */

export type Overlay = null | 'palette' | 'settings' | 'summary-sheet' | 'whats-new' | 'disclaimer' | 'app-log' | 'start-clean'
export type SettingsSection = 'appearance' | 'editor' | 'data' | 'shortcuts' | 'whats-new'
export type MobileView = 'editor' | 'sheets'
export type KeypadMode = 'keypad' | 'system'

const STORAGE_KEY = 'jotcalc-ui-v1'

export type UiState = {
  sidebarHidden: boolean
  summaryOpen: boolean
  overlay: Overlay
  /** Section the settings dialog should scroll to when it opens */
  settingsSection: SettingsSection | null
  mobileView: MobileView
  keypadMode: KeypadMode
  setSidebarHidden: (hidden: boolean) => void
  toggleSidebar: () => void
  setSummaryOpen: (open: boolean) => void
  toggleSummary: () => void
  openOverlay: (overlay: Exclude<Overlay, null>, settingsSection?: SettingsSection) => void
  closeOverlay: () => void
  setMobileView: (view: MobileView) => void
  setKeypadMode: (mode: KeypadMode) => void
}

type PersistedUi = { sidebarHidden: boolean; summaryOpen: boolean }

/**
 * The summary panel is shown when the user has it open AND the sheet has
 * content (S4): on an empty sheet the toggle still flips the stored
 * preference, but the panel stays hidden until there is something to total.
 */
export function summaryVisible(summaryOpen: boolean, content: string): boolean {
  return summaryOpen && content.trim() !== ''
}

/** Storage that never throws (same contract as editorPrefsStore). */
const uiStorage: StateStorage = {
  getItem: (name) => {
    try {
      const value = localStorage.getItem(name)
      return typeof value === 'string' ? value : null
    } catch {
      return null
    }
  },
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

export const useUiStore = create<UiState>()(
  persist<UiState, [], [], PersistedUi>(
    (set) => ({
      sidebarHidden: false,
      summaryOpen: true,
      overlay: null,
      settingsSection: null,
      mobileView: 'editor',
      keypadMode: 'keypad',
      setSidebarHidden: (sidebarHidden) => set({ sidebarHidden }),
      toggleSidebar: () => set((state) => ({ sidebarHidden: !state.sidebarHidden })),
      setSummaryOpen: (summaryOpen) => set({ summaryOpen }),
      toggleSummary: () => set((state) => ({ summaryOpen: !state.summaryOpen })),
      openOverlay: (overlay, settingsSection) =>
        set({ overlay, settingsSection: overlay === 'settings' ? (settingsSection ?? null) : null }),
      closeOverlay: () => set({ overlay: null, settingsSection: null }),
      setMobileView: (mobileView) => set({ mobileView }),
      setKeypadMode: (keypadMode) => set({ keypadMode }),
    }),
    {
      name: STORAGE_KEY,
      storage: createJSONStorage(() => uiStorage),
      partialize: (state): PersistedUi => ({
        sidebarHidden: state.sidebarHidden,
        summaryOpen: state.summaryOpen,
      }),
      merge: (persisted, current) => {
        const stored = persisted as Partial<PersistedUi> | undefined
        return {
          ...current,
          sidebarHidden:
            typeof stored?.sidebarHidden === 'boolean' ? stored.sidebarHidden : current.sidebarHidden,
          summaryOpen: typeof stored?.summaryOpen === 'boolean' ? stored.summaryOpen : current.summaryOpen,
        }
      },
    },
  ),
)
