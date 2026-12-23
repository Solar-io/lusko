# JotCalc — Architecture

## Goals & Scope

Build a natural-language calculator notepad with reactive recalculation, line/variable references, SI/locale-aware formatting, rich unit/date/time/currency support, and responsive UX for desktop (two-column editor/results) and mobile (drawer navigation, slim results rail, running total) per `docs/ui_design/` mocks.

## Technology Stack

- Runtime: TypeScript + React + Vite.
- Styling/UX: Tailwind CSS; JetBrains Mono for calculations; theme tokens for light/dark/custom palettes.
- State: Zustand store (UI/document state); TanStack Query optional for network caches (FX/crypto).
- Persistence: Dexie (IndexedDB) for sheets, settings, cached rates; localStorage only for lightweight flags.
- Calculation Engine: Runs in a Web Worker to keep UI responsive; decimal math via `decimal.js` (or similar) to avoid FP drift.
- Testing: Vitest + React Testing Library; Playwright for e2e (desktop + mobile viewports); mock Service Worker for offline/FX tests.

## System Overview

1. UI Shell (React): Sidebar/folders, sheet list, header actions, editor/results panes, running total footer, mobile drawer/overlay.
2. Document Layer: In-memory document model mirrors IndexedDB; emits change events to the calc engine worker.
3. Calc Engine Worker: Parses lines → builds/updates dependency graph → evaluates → returns per-line results and aggregated totals.
4. Services:
   - Formatting service (SI notation, locale separators, currency masks).
   - Conversion service (units, dates/times, timezones, currency/crypto with caching and fallbacks).
   - Export/import service (text/CSV/HTML/PDF/JSON), running in worker when heavy.
5. Persistence Layer: Dexie tables for sheets, metadata (recents/favorites), settings/themes, cached FX/crypto rates, and sync checkpoints.
6. Background: Service Worker for PWA caching of app shell + engine bundle; optional background sync for rate refresh.

## Data Model (Draft)

- `Sheet`: { id, name, folderId, createdAt, updatedAt, lines: LineRef[], metadata (favorites, recents) }.
- `Line`: { id, sheetId, order, rawText, tokens, ast, type (calc|text|comment|heading|label), references: {lineIds, vars}, result, error, formatting }.
- `VariableRegistry`: map name → { latestLineId, value, units?, currency?, precision } supporting forward/back references.
- `DependencyGraph`: DAG where nodes = lines/variables, edges = dependency links; supports incremental updates and topological recompute.
- `Settings`: { theme, locale, decimalSeparator, defaultCurrency, defaultTimezone, customUnits[], customVariables[], keyboard prefs }.
- `Cache`: { fxRates: {base, asOf, rates, source}, cryptoRates: {...}, unitTableVersion }.

## Calculation Engine

- Lexer/Parser: Tokenizes mixed text + expressions; supports numbers (SI suffixes), units, currency symbols, percentages, ratios, dates/times, labels/comments/markdown headings; tolerant to plain text lines.
- AST Evaluation: Uses decimal math; operator set includes + - * / ^, percentage forms (add w/ %; X as % of Y; reverse %), ratios, cross-multiplication, sums/subtotals.
- Units & Conversions: Table-driven unit system (length/mass/volume/temp/storage/CSS) with normalization and dimensional analysis; temperature uses affine transforms; CSS units aware of DPI base where needed.
- Dates/Times: Helpers for date arithmetic, ranges, timezone conversions, current time lookup.
- Currency/Crypto: Conversion pipeline -> rate provider -> cache -> formatter; supports historical dates and live refresh; resilient when offline (stale cache + warning).
- Graph + Incremental Recalc: On line edit, diff tokens, update dependency graph, topologically recompute affected subgraph only; emits results/errors per line and running totals/subtotals.
- Formatting: Locale-aware decimal separator and grouping, SI suffix application, currency symbol placement; hover/long-press reveals canonical value.
- API Surface (worker):
  - `setDocument(lines)` / `applyPatch(lineId, rawText)`
  - `compute()` (incremental) returns `{ results[], totals, diagnostics }`
  - `formatPreview(fragment, locale)` for autocomplete/scrubber previews.

## UI Architecture

- Desktop layout: Sidebar (sheets/folders/search), header actions, editor with line numbers and syntax highlighting, right results column, running total card.
- Mobile layout: Collapsible drawer for sheets, slim results rail, running total panel, footer actions (undo/search/export/share); overlays for menu and future custom keypad.
- Components: `AppShell`, `Sidebar`, `SheetHeader`, `EditorPane`, `ResultsPane`, `RunningTotal`, `KeyboardShortcutsBar`, `MobileFooter`, `ThemeProvider`.
- Interaction: Drag-and-drop line reorder (updates `order` + graph), number scrubber (ctrl-click/long-press -> inline slider feeding `applyPatch`), autocomplete (Esc), keyboard shortcuts (Cmd+N/F), swipe gestures for rows.
- Accessibility: Focus-visible styles, ARIA labeling for results list, 44px touch targets, prefers-reduced-motion respect.
- Rendering perf: Virtualized editor/results list for 1000+ lines; debounced worker posts; requestAnimationFrame batching for highlights.

## Persistence, Offline, Sync

- Autosave: debounce + flush to IndexedDB on change; journal for crash recovery.
- Export/Import: Worker-based serializers for text/CSV/HTML/JSON; PDF via headless print (later); iOS share hooks from mobile shell.
- Offline: Service worker caches app shell + worker bundle; cached rates with staleness indicators; queue mutations if sync added later.
- Sync (future): Abstract provider interface; conflict policy = last-writer-wins per line with merge hints; bookmarks for recents/favorites.

## External Services

- FX/Crypto Providers: frankfurter.app for fiat (ECB-based, free, no API key) and CoinGecko for crypto (spot + historical). Adapter caches responses in Dexie with TTL and remains swappable for future providers; add background refresh via SW/app idle if rate limits allow.
- Usage counts: an anonymous, cookie-free beacon (`src/services/usage.ts`). Built in only when `JOTCALC_BEACON_URL` is set at build time; dev, test and plain builds post nothing. Privacy wording is in the README.
- Problem reports: the vendored shared reporter (`vendor/reporter`) wired in `src/report/`, loaded as its own chunk. Uploads only when the build has all four `JOTCALC_REPORT_*` settings (`report-env.ts`); otherwise it makes no request and the app shows no "Report a problem" entry (Settings, command palette, shortcut).
- First-run notice: `src/lib/disclaimer.ts` and `DisclaimerDialog`; shown once (`jotcalc-disclaimer-v1` in local storage), reopened from Settings > About. Its usage section follows whether the build has a beacon. `DISCLAIMER.md` carries the same text.

## Directory Layout (planned)

- `src/` — app entry, routes (if any), providers.
- `src/components/` — UI components (desktop/mobile shared primitives).
- `src/modules/engine/` — lexer/parser, AST, evaluator, dependency graph, worker harness, tests.
- `src/modules/conversions/` — units, dates/times, currency adapters, formatting.
- `src/state/` — Zustand stores, selectors, actions.
- `src/services/` — persistence (Dexie), exports/imports, telemetry, feature flags.
- `src/styles/` — Tailwind config, theme tokens.
- `tests/unit|integration|e2e/` — Vitest and Playwright suites; fixtures in `fixtures/`.

## Testing Strategy

- Unit: parser tokens/AST, dependency graph updates, numeric formatting, unit/date converters, currency adapter mocks.
- Integration: worker API contracts, editor -> worker -> results loop, persistence roundtrip (Dexie in-memory), PWA offline fallback.
- E2E: Desktop/mobile viewports verifying editing, autocomplete, drag/drop reorder, number scrubber, running totals, theme switching.

## Implementation Snapshot (M0–M5 partial)

- React + Vite + Tailwind scaffold with responsive desktop/mobile shells mirroring mocks; sidebar drawer overlay on mobile; editor with line numbers and results rail with running total; dark-mode toggle.
- Worker-backed calculation engine (expr-eval + Decimal) with SI suffixes, percentages, currency stripping, unit normalization (length/mass/volume/storage/css/temp), date/time helpers (`date/today/now/addDays/addHours/diffDays/tz`), headings/sections, labels/comments, running + section totals, and iterative resolution for forward/back references.
- Zustand store for document state; Dexie/IndexedDB autosave/load of last sheet; recalculation debounced; inline error surfacing per line.
- Vitest coverage for engine math, SI suffixes, unit normalization, and date/time helpers; lint configured.

## As built: the 2026-09-30 redesign

This section describes the code as it is after the first-pass redesign (`docs/plans/FIRST_PASS_BUILD_PLAN.md`,
design handoff `docs/design_handoff_2026-09-30/`). Where it disagrees with the planning sections above, this one
is right. In particular the engine no longer runs in a Web Worker (E2 below): `useCalcEngine` evaluates on the
main thread, and there is no dependency graph; `evaluateDocument` resolves forward and backward references by
retrying unresolved lines.

### Where state lives (plan 1.2)

| State | Home | Persisted |
|---|---|---|
| Theme mode (Light / Dark / Auto), plus the chosen light and dark palette (`lib/themes.ts`) | `themeStore` | `jotcalc-theme-v4` (migrates `-v3` / `-v2`; a record without palettes reads as Honey and Dusk) |
| Editor typeface and text size | `editorPrefsStore` | `jotcalc-editor-prefs` |
| `sidebarHidden`, `summaryOpen` | `uiStore` | `jotcalc-ui-v1` |
| `overlay` (`null`, `palette`, `settings`, `summary-sheet`), `settingsSection`, `mobileView`, `keypadMode` | `uiStore` | no |
| The open sheet's id | `sheetSession` (`show`) | `jotcalc-open-sheet-v1`; `bootSession` reopens it, or the newest sheet when it no longer exists |
| Export / More menu open | local state in `Menu` | no |
| Sheet filter query and highlight | local state in `Sidebar` (highlight exposed with `aria-activedescendant`) | no |
| `content`, `lines`, `results`, `selectionStart`, `selectionEnd`, `editorFocused` | `documentStore` | the sheet itself, via autosave |
| Undo history | a ref inside `Ledger` (`lib/editHistory.ts`) | no; reset when another sheet opens or the text changes from outside |
| Rates `updatedAt`, `stale`, `refreshing`, `version` | `ratesStore` | no (the snapshot is in Dexie) |
| Save state (`saved`, `saving`, `error`) and `online` | `useAutosave` in `App` | no |

- Sheet actions (open, new, delete, pin, import, export, save) are plain functions in `src/state/sheetSession.ts`.
  The shell, the command registry, the palette and the phone UI all call them through `hooks/useShellActions.ts`.
- One `overlay` field, so two modals can never be open at once. The summary panel is shown when `summaryOpen` and
  the sheet has content.
- The command registry (`lib/commands.ts`) drives the palette, the global shortcuts (`KeyboardLayer`) and the
  shortcut list in Settings.
- Summary, status-bar and row values are pure selectors over the engine's `LineResult[]`: `lib/summary.ts`,
  `lib/selectionStats.ts`, `lib/rowValue.ts`, `lib/errorWording.ts`. The UI never reads the engine's
  `runningTotal`, `sections` or `subtotal`. Totals are per unit, never converted, and leave out lines that only
  restate another line (ADR-20260930-004).

### The ledger contract (plan section 2)

`src/components/Ledger.tsx` is rendered rows with a transparent textarea laid over them:

```
main.ledger              centres the column, paints the editor ground
  div.ledger-column      at most 1040px wide; positioning box for the value rule
    div.ledger-scroll    the scroller (vertical and horizontal)
      div.ledger-canvas
        LedgerRow *      gutter / expression / value cell (number + unit)
        textarea         covers gutter + expression, never the value cells
        EmptyState       only while the sheet is empty, above the textarea
        popups           autocomplete, number scrub
    div.value-rule
```

- **Glyph advance is sacred.** Every row is exactly `--row` tall and never wraps. The textarea has the same
  line-height and the same text inset (`--lg-gutter + --lg-pad`). Syntax tokens change colour and
  `text-decoration` only; weight changes apply only under `[data-editor-font="mono"]`.
  `tokenizeLine(line).map(t => t.text).join('') === line` for every line.
- **Geometry lives in CSS variables only:** `--lg-gutter`, `--lg-pad`, `--lg-num`, `--lg-unit` and `--lg-sbw` on
  `.ledger` in `index.css`, overridden by the phone media query. `--lg-sbw` (the scroller's scrollbar width) is
  measured by a `ResizeObserver`. No TypeScript constant repeats them.
- **Line numbers** are in IBM Plex Mono whatever the editor typeface; only the expression takes the chosen face.
- **The caret you see** is drawn by the current row from a mirror of the text before it (`.caret-track`), so the
  browser's own text layout places it in any typeface. The textarea's caret is transparent.
- **One write path.** Every change the editor makes goes through `applyContent`: typing and paste (the textarea's
  `onChange`), Enter, Backspace, the phone keypad's keys, the token strip, palette inserts, example rows,
  autocomplete, the operator prepend, the number scrub and the gutter drag. In order it:
  1. runs the text through `lib/editPipeline.ts` (`applyEdit`: operator spacing, display glyphs, thousands);
  2. renumbers `lineN` references for any lines the edit inserted, deleted or moved (`lib/lineRefs.ts`,
     ADR-20260930-003);
  3. records the write for undo (`lib/editHistory.ts`);
  4. writes text, name and selection to `documentStore`; a layout effect then puts the textarea's selection where
     the store says.
- **Undo is the ledger's own.** ⌘Z / ⇧⌘Z / Ctrl+Y and the Edit menu (`beforeinput` `historyUndo` /
  `historyRedo`) step through the recorded writes; the browser's undo is never used, because the ledger rewrites
  the textarea's value from code.
- **Selection syncing.** `onSelect`, `onKeyUp` and `onClick` copy the textarea's selection into the store, except
  while a selection written from code is waiting for the commit (React fires `onSelect` for the keydown itself,
  when the textarea still holds the old text).
- **Values.** One sticky cell per row spans the number and unit tracks. Click copies what it shows; ⌘⇧C ("Copy
  this line's value") copies the caret line's value the same way. Heading rows show their section's single-unit
  total; error rows show the plain-language reason; a line still being typed shows a muted `…`.
- **Import** accepts only the JSON the app exports (`services/backupRestore.ts`). A single sheet fills an empty sheet or
  creates a new one; an Export all backup is merged by id, keeping the copy with the later `updatedAt`. Neither goes
  through the ledger, so there are no references to renumber and no undo step.
- **Folder backup** (Settings > Data) writes the Export all backup to `jotcalc-backup.json` in a folder the user
  picks, through the File System Access API: `services/folderBackup.ts` does the browser calls and remembers the
  folder handle in its own small database, `jotcalc-folder-backup`; `state/folderBackupStore.ts` decides when to
  write (1.5 s after the stored sheets last changed, skipped when nothing changed) and holds the state the row and
  the notice show. Support is a feature check (`showDirectoryPicker`), never a browser name. On a later visit the
  browser may want the user's OK again: the backup is paused, and Allow (a click, so the browser may ask) resumes it.

### Engine changes made for the redesign

- E1: `LineResult.magnitude`, the number `display` shows, in `unit` (ADR-20260930-005).
- E2: the calc worker is removed; evaluation is synchronous on the main thread (ADR-20260930-006).
- Currency and date semantics: ADR-20260930-001 and ADR-20260930-002.

## Performance & Resilience

- Budget: <100ms recalculation for typical edits; virtualization for 1000+ lines; lazy-load heavy modules (PDF, large unit tables).
- Error Handling: Surface per-line diagnostics; stale data badges for offline FX; safe fallbacks when providers unavailable.
- Security: No hardcoded paths; sanitize exports; guard against XSS in rendered results by keeping rendering client-side only.

## Earlier storage names

The database, localStorage keys and cache were renamed to `jotcalc-*` once. `src/services/legacyMigration.ts`
copies the earlier ones across on first launch (keys before any store reads them, via `legacyStorageBoot`;
the database in Dexie's `ready` handler) and never changes or deletes the earlier data. Any future storage
rename needs a copy-across migration like it.
