import { migrateLegacyLocalStorage } from './legacyMigration'

// Imported first by main.tsx, so the copy of the earlier localStorage keys is
// done before any store module reads its own key while it is being imported.
try {
  migrateLegacyLocalStorage(localStorage)
} catch {
  // No localStorage: nothing to carry across.
}
