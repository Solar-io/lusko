import type { SheetRecord } from '../services/db'
import type { FunctionEntry } from './functionCatalog'

/**
 * Command registry (build plan 1.5). One list drives the command palette,
 * the global keyboard shortcuts and the shortcut list in Settings, so the
 * three cannot drift apart.
 *
 * Commands do nothing themselves: `run` calls an action on the
 * `CommandContext`, which the shell builds from its stores and services.
 * That keeps this module free of React and of store imports.
 */

/** `mod` means meta (⌘) or ctrl */
export type Shortcut = { key: string; mod?: boolean; shift?: boolean }

export type ExportFormat = 'csv' | 'json' | 'html'
export type ThemeChoice = 'light' | 'dark' | 'auto'
export type OverlayName = null | 'palette' | 'settings' | 'summary-sheet' | 'whats-new' | 'disclaimer' | 'app-log' | 'start-clean'

export type CommandActions = {
  newSheet: () => void | Promise<void>
  focusFilter: () => void
  openPalette: () => void
  /** Settings, opened at the shortcut list or the What's new view */
  openSettings: (section?: 'shortcuts' | 'whats-new') => void
  /** The "About using JotCalc" notice */
  showTerms: () => void
  /** The problem report dialog */
  reportProblem: () => void
  toggleSummary: () => void
  toggleSidebar: () => void
  exportSheet: (format: ExportFormat) => void
  exportAll: () => void
  importSheet: () => void
  togglePin: () => void
  deleteSheet: () => void | Promise<void>
  setTheme: (mode: ThemeChoice) => void
  /** Copy the caret line's value, as a click on its value cell does */
  copyLineValue: () => void
}

export type CommandContext = {
  /** Live name of the open sheet */
  sheetName: string
  sheetCount: number
  /** False on an empty sheet: there is nothing to export */
  sheetHasContent: boolean
  sheetPinned: boolean
  overlay: OverlayName
  /** True on macOS / iOS (⌘), false elsewhere (Ctrl); shortcut hints follow it. Apple when absent. */
  apple?: boolean
  /** The theme the user chose; the command that would pick it again is hidden. Unknown when absent. */
  themeMode?: ThemeChoice
  /** False in a build that cannot send reports: "Report a problem" is hidden. Available when absent. */
  reportAvailable?: boolean
  actions: CommandActions
}

export type Command = {
  id: string
  title: string
  keywords?: string[]
  shortcut?: Shortcut
  /** Right-aligned context in the palette row (a sheet name, a count) */
  hint?: (c: CommandContext) => string | undefined
  /** Hidden from the palette and deaf to its shortcut while this is false */
  when?: (c: CommandContext) => boolean
  run: (c: CommandContext) => void | Promise<void>
}

const COPY_VALUE_SHORTCUT: Shortcut = { key: 'c', mod: true, shift: true }

const hasContent = (c: CommandContext) => c.sheetHasContent
const sheetCountHint = (c: CommandContext) => `${c.sheetCount} ${c.sheetCount === 1 ? 'sheet' : 'sheets'}`

export const COMMANDS: readonly Command[] = [
  {
    id: 'sheet.export.csv',
    title: 'Export sheet as CSV',
    keywords: ['download', 'save', 'spreadsheet'],
    hint: (c) => c.sheetName,
    when: hasContent,
    run: (c) => c.actions.exportSheet('csv'),
  },
  {
    id: 'sheet.export.json',
    title: 'Export sheet as JSON',
    keywords: ['download', 'save'],
    hint: (c) => c.sheetName,
    when: hasContent,
    run: (c) => c.actions.exportSheet('json'),
  },
  {
    id: 'sheet.export.html',
    title: 'Export sheet as HTML',
    keywords: ['download', 'save', 'web page'],
    hint: (c) => c.sheetName,
    when: hasContent,
    run: (c) => c.actions.exportSheet('html'),
  },
  {
    id: 'sheets.exportAll',
    title: 'Export all sheets as a backup',
    keywords: ['download', 'save', 'archive'],
    hint: sheetCountHint,
    run: (c) => c.actions.exportAll(),
  },
  {
    id: 'sheet.new',
    title: 'New sheet',
    keywords: ['create', 'add'],
    shortcut: { key: 'n', mod: true },
    run: (c) => c.actions.newSheet(),
  },
  {
    id: 'sheet.filter',
    title: 'Find a sheet',
    keywords: ['filter', 'search'],
    shortcut: { key: 'f', mod: true },
    run: (c) => c.actions.focusFilter(),
  },
  {
    id: 'line.copyValue',
    title: "Copy this line's value",
    keywords: ['clipboard', 'result', 'answer'],
    shortcut: COPY_VALUE_SHORTCUT,
    // ⇧⌘C is not a chord people guess, so the row says it.
    hint: (c) => formatShortcut(COPY_VALUE_SHORTCUT, c.apple ?? true),
    when: hasContent,
    run: (c) => c.actions.copyLineValue(),
  },
  {
    id: 'sheet.pin',
    title: 'Pin or unpin this sheet',
    keywords: ['favourite', 'favorite', 'star'],
    hint: (c) => (c.sheetPinned ? 'Pinned' : undefined),
    run: (c) => c.actions.togglePin(),
  },
  {
    id: 'sheet.delete',
    title: 'Delete sheet',
    keywords: ['remove', 'trash'],
    hint: (c) => c.sheetName,
    run: (c) => c.actions.deleteSheet(),
  },
  {
    id: 'theme.light',
    title: 'Switch to the light theme',
    keywords: ['appearance', 'mode', 'colour', 'color'],
    when: (c) => c.themeMode !== 'light',
    run: (c) => c.actions.setTheme('light'),
  },
  {
    id: 'theme.dark',
    title: 'Switch to the dark theme',
    keywords: ['appearance', 'mode', 'colour', 'color'],
    when: (c) => c.themeMode !== 'dark',
    run: (c) => c.actions.setTheme('dark'),
  },
  {
    id: 'theme.auto',
    title: 'Match the system theme',
    keywords: ['appearance', 'mode', 'auto', 'colour', 'color'],
    when: (c) => c.themeMode !== 'auto',
    run: (c) => c.actions.setTheme('auto'),
  },
  {
    id: 'sidebar.toggle',
    title: 'Show or hide the sidebar',
    keywords: ['focus mode', 'sheets', 'toggle'],
    shortcut: { key: '\\', mod: true },
    run: (c) => c.actions.toggleSidebar(),
  },
  {
    id: 'summary.toggle',
    title: 'Show or hide the summary',
    keywords: ['total', 'sections', 'issues', 'toggle', 'panel'],
    shortcut: { key: '.', mod: true },
    // An empty sheet shows no panel, so there is nothing to show or hide.
    when: hasContent,
    run: (c) => c.actions.toggleSummary(),
  },
  {
    id: 'settings.open',
    title: 'Open settings',
    keywords: ['preferences', 'options', 'typeface', 'text size'],
    shortcut: { key: ',', mod: true },
    run: (c) => c.actions.openSettings(),
  },
  {
    id: 'shortcuts.show',
    title: 'Keyboard shortcuts',
    keywords: ['keys', 'help', 'hotkeys'],
    shortcut: { key: '/', mod: true },
    run: (c) => c.actions.openSettings('shortcuts'),
  },
  {
    id: 'whats-new.show',
    title: "What's new in JotCalc",
    keywords: ['changelog', 'release notes', 'updates', 'version', 'new features', 'bug fixes'],
    run: (c) => c.actions.openSettings('whats-new'),
  },
  {
    id: 'terms.show',
    title: 'About using JotCalc',
    keywords: ['disclaimer', 'terms', 'warranty', 'privacy', 'legal', 'backups', 'usage'],
    run: (c) => c.actions.showTerms(),
  },
  {
    id: 'report.problem',
    title: 'Report a problem',
    keywords: ['bug', 'feedback', 'idea', 'feature request', 'issue', 'support', 'send'],
    when: (c) => c.reportAvailable !== false,
    run: (c) => c.actions.reportProblem(),
  },
  {
    id: 'palette.open',
    title: 'Search or run a command',
    keywords: ['palette'],
    shortcut: { key: 'k', mod: true },
    // Not listed inside the palette itself.
    when: (c) => c.overlay !== 'palette',
    run: (c) => c.actions.openPalette(),
  },
]

type ShortcutEvent = Pick<KeyboardEvent, 'key' | 'metaKey' | 'ctrlKey' | 'shiftKey'>

/**
 * The command bound to a key event, or null. `mod` and `shift` must match
 * exactly, so a plain `k` never triggers ⌘K and ⇧⌘K is a different chord.
 */
export function matchShortcut(
  e: ShortcutEvent,
  cmds: readonly Command[],
  ctx: CommandContext,
): Command | null {
  const key = e.key.toLowerCase()
  const mod = e.metaKey || e.ctrlKey
  for (const command of cmds) {
    const shortcut = command.shortcut
    if (!shortcut) continue
    if (shortcut.key.toLowerCase() !== key) continue
    if (Boolean(shortcut.mod) !== mod) continue
    if (Boolean(shortcut.shift) !== e.shiftKey) continue
    if (command.when && !command.when(ctx)) continue
    return command
  }
  return null
}

/** `⌘K` on Apple platforms, `Ctrl+K` elsewhere. */
export function formatShortcut(shortcut: Shortcut, apple: boolean): string {
  const key = shortcut.key.length === 1 ? shortcut.key.toUpperCase() : shortcut.key
  if (apple) return `${shortcut.shift ? '⇧' : ''}${shortcut.mod ? '⌘' : ''}${key}`
  return [shortcut.mod ? 'Ctrl' : '', shortcut.shift ? 'Shift' : '', key].filter(Boolean).join('+')
}

export type MatchRange = [start: number, end: number]

/** True when `index` begins a word (start of text, or after a non-alphanumeric). */
function isWordStart(text: string, index: number): boolean {
  return index === 0 || !/[A-Za-z0-9]/.test(text[index - 1])
}

/**
 * One case-insensitive occurrence of `query` in `text` as a single
 * `[start, end)` run, or `[]`: the first occurrence that starts a word if
 * there is one, else the first occurrence. One contiguous run is what the
 * palette highlights; this is a substring match, not a fuzzy one.
 */
export function matchRanges(text: string, query: string): MatchRange[] {
  const needle = query.trim().toLowerCase()
  if (needle === '') return []
  const haystack = text.toLowerCase()
  const first = haystack.indexOf(needle)
  if (first === -1) return []
  for (let index = first; index !== -1; index = haystack.indexOf(needle, index + 1)) {
    if (isWordStart(text, index)) return [[index, index + needle.length]]
  }
  return [[first, first + needle.length]]
}

function startsWord(text: string, ranges: MatchRange[]): boolean {
  return ranges.length > 0 && isWordStart(text, ranges[0][0])
}

/** Word-start matches first; otherwise the incoming order is kept (sort is stable). */
function rankWordStartFirst<T>(rows: T[], isWordStart: (row: T) => boolean): T[] {
  return [...rows].sort((a, b) => Number(isWordStart(b)) - Number(isWordStart(a)))
}

/** The trimmed line of `content` that holds the first occurrence of `query`. */
export function matchLine(content: string, query: string): string | null {
  const needle = query.trim().toLowerCase()
  if (needle === '') return null
  for (const line of content.split('\n')) {
    if (line.toLowerCase().includes(needle)) return line.trim()
  }
  return null
}

export type PaletteActionRow = { command: Command; ranges: MatchRange[] }
export type PaletteSheetRow = {
  sheet: SheetRecord
  match: 'name' | 'body' | null
  /** Highlight in the sheet name */
  ranges: MatchRange[]
  /** For a body match: the line that matched, and the highlight inside it */
  snippet: string | null
  snippetRanges: MatchRange[]
}
export type PaletteInsertRow = { fn: FunctionEntry; ranges: MatchRange[] }

export type PaletteSources = {
  commands: readonly Command[]
  sheets: readonly SheetRecord[]
  functions: readonly FunctionEntry[]
}

export type PaletteResults = {
  actions: PaletteActionRow[]
  sheets: PaletteSheetRow[]
  insert: PaletteInsertRow[]
}

const RECENT_SHEETS_WHEN_IDLE = 5

/**
 * Palette results for a query.
 *
 * - Empty query: every available action, the five most recently edited
 *   sheets, and no Insert group.
 * - Actions match on title, else on a keyword (then nothing is highlighted).
 * - Sheets match on name, else on body (the row then carries the matching line).
 * - Insert matches on the function name; ranges index into its `signature`.
 * - In every group a match at the start of a word outranks one mid-word.
 */
export function searchPalette(query: string, sources: PaletteSources, ctx: CommandContext): PaletteResults {
  const needle = query.trim().toLowerCase()
  const available = sources.commands.filter((command) => !command.when || command.when(ctx))
  const newestFirst = [...sources.sheets].sort((a, b) => b.updatedAt - a.updatedAt)

  if (needle === '') {
    return {
      actions: available.map((command) => ({ command, ranges: [] })),
      sheets: newestFirst.slice(0, RECENT_SHEETS_WHEN_IDLE).map((sheet) => ({
        sheet,
        match: null,
        ranges: [],
        snippet: null,
        snippetRanges: [],
      })),
      insert: [],
    }
  }

  const actions: PaletteActionRow[] = []
  for (const command of available) {
    const ranges = matchRanges(command.title, needle)
    if (ranges.length > 0 || command.keywords?.some((keyword) => keyword.toLowerCase().includes(needle))) {
      actions.push({ command, ranges })
    }
  }

  const nameRows: PaletteSheetRow[] = []
  const bodyRows: PaletteSheetRow[] = []
  for (const sheet of newestFirst) {
    const ranges = matchRanges(sheet.name, needle)
    if (ranges.length > 0) {
      nameRows.push({ sheet, match: 'name', ranges, snippet: null, snippetRanges: [] })
      continue
    }
    const snippet = matchLine(sheet.content, needle)
    if (snippet !== null) {
      bodyRows.push({ sheet, match: 'body', ranges: [], snippet, snippetRanges: matchRanges(snippet, needle) })
    }
  }

  const insert: PaletteInsertRow[] = []
  for (const fn of sources.functions) {
    const ranges = matchRanges(fn.name, needle)
    if (ranges.length > 0) insert.push({ fn, ranges })
  }

  return {
    actions: rankWordStartFirst(actions, (row) => startsWord(row.command.title, row.ranges)),
    sheets: [
      ...rankWordStartFirst(nameRows, (row) => startsWord(row.sheet.name, row.ranges)),
      ...bodyRows,
    ],
    insert: rankWordStartFirst(insert, (row) => startsWord(row.fn.name, row.ranges)),
  }
}
