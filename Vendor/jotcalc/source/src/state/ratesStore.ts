import { create } from 'zustand'
import { getRatesMeta, initRates, refreshRates } from '../modules/engine/currencyRates'

/**
 * UI-facing view of the exchange rates (X4). The rates themselves live in the
 * engine's module-level map; this store only mirrors their metadata and
 * exposes `version`, a counter the calc hook depends on so visible values
 * recompute when the rates change. Nothing here is persisted: the snapshot is
 * already in Dexie.
 */
export type RatesState = {
  /** When the loaded rates were fetched; null while only the built-in defaults are in use */
  updatedAt: number | null
  /** True while the rates come from the offline snapshot and no refresh has succeeded since */
  stale: boolean
  refreshing: boolean
  /** Bumped whenever the engine's rate map changed */
  version: number
  /** Boot: load the offline snapshot, if there is one. */
  init: () => Promise<void>
  /**
   * Fetch fresh rates. `force` (default true) skips the 6-hour quote cache so
   * "Refresh now" really refreshes; the boot call can pass `force: false`.
   */
  refresh: (opts?: { force?: boolean }) => Promise<void>
}

export const useRatesStore = create<RatesState>((set, get) => ({
  updatedAt: null,
  stale: false,
  refreshing: false,
  version: 0,
  init: async () => {
    await initRates()
    const meta = getRatesMeta()
    // A snapshot was loaded iff the engine now reports a timestamp.
    if (meta.updatedAt === null) return
    set((state) => ({ updatedAt: meta.updatedAt, stale: meta.stale, version: state.version + 1 }))
  },
  refresh: async (opts = {}) => {
    if (get().refreshing) return
    const startedAt = Date.now()
    set({ refreshing: true })
    try {
      // refreshRates never rejects; success shows up as a fresh timestamp.
      await refreshRates({ force: opts.force ?? true })
    } finally {
      const meta = getRatesMeta()
      const succeeded = meta.updatedAt !== null && meta.updatedAt >= startedAt && !meta.stale
      set((state) =>
        succeeded
          ? { refreshing: false, updatedAt: meta.updatedAt, stale: false, version: state.version + 1 }
          : { refreshing: false },
      )
    }
  },
}))
