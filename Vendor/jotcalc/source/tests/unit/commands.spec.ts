import { describe, expect, it, vi } from 'vitest'
import {
  COMMANDS,
  formatShortcut,
  matchRanges,
  matchShortcut,
  searchPalette,
} from '../../src/lib/commands'
import type { CommandActions, CommandContext } from '../../src/lib/commands'
import { FUNCTION_CATALOG } from '../../src/lib/functionCatalog'
import { SHEETS } from './fixtures/sheets'

function makeContext(overrides: Partial<CommandContext> = {}): CommandContext {
  const actions: CommandActions = {
    newSheet: vi.fn(),
    focusFilter: vi.fn(),
    openPalette: vi.fn(),
    openSettings: vi.fn(),
    showTerms: vi.fn(),
    reportProblem: vi.fn(),
    toggleSummary: vi.fn(),
    toggleSidebar: vi.fn(),
    exportSheet: vi.fn(),
    exportAll: vi.fn(),
    importSheet: vi.fn(),
    togglePin: vi.fn(),
    deleteSheet: vi.fn(),
    setTheme: vi.fn(),
    copyLineValue: vi.fn(),
  }
  return {
    sheetName: 'Kitchen remodel',
    sheetCount: 6,
    sheetHasContent: true,
    sheetPinned: true,
    overlay: null,
    actions,
    ...overrides,
  }
}

const key = (k: string, mods: { meta?: boolean; ctrl?: boolean; shift?: boolean } = {}) => ({
  key: k,
  metaKey: mods.meta ?? false,
  ctrlKey: mods.ctrl ?? false,
  shiftKey: mods.shift ?? false,
})

describe('matchShortcut', () => {
  it('mod+K resolves to palette.open; plain K does not', () => {
    const ctx = makeContext()
    expect(matchShortcut(key('k', { meta: true }), COMMANDS, ctx)?.id).toBe('palette.open')
    expect(matchShortcut(key('K', { ctrl: true }), COMMANDS, ctx)?.id).toBe('palette.open')
    expect(matchShortcut(key('k'), COMMANDS, ctx)).toBeNull()
    // A different chord: shift is not part of the binding.
    expect(matchShortcut(key('k', { meta: true, shift: true }), COMMANDS, ctx)).toBeNull()
  })

  it('resolves the other documented chords', () => {
    const ctx = makeContext()
    const chords: Array<[string, string]> = [
      ['n', 'sheet.new'],
      ['f', 'sheet.filter'],
      [',', 'settings.open'],
      ['.', 'summary.toggle'],
      ['/', 'shortcuts.show'],
      ['\\', 'sidebar.toggle'],
    ]
    expect(chords).toHaveLength(6)
    for (const [k, id] of chords) {
      expect(matchShortcut(key(k, { meta: true }), COMMANDS, ctx)?.id).toBe(id)
      expect(matchShortcut(key(k), COMMANDS, ctx)).toBeNull()
    }
  })

  it('mod+shift+C copies the line value; mod+C alone stays the browser copy', () => {
    const ctx = makeContext()
    // With shift held the key arrives upper-case.
    expect(matchShortcut(key('C', { meta: true, shift: true }), COMMANDS, ctx)?.id).toBe('line.copyValue')
    expect(matchShortcut(key('c', { ctrl: true, shift: true }), COMMANDS, ctx)?.id).toBe('line.copyValue')
    expect(matchShortcut(key('c', { meta: true }), COMMANDS, ctx)).toBeNull()
    expect(matchShortcut(key('C', { shift: true }), COMMANDS, ctx)).toBeNull()
    // Nothing to copy on an empty sheet: the chord is left alone.
    expect(matchShortcut(key('C', { meta: true, shift: true }), COMMANDS, makeContext({ sheetHasContent: false }))).toBeNull()
  })

  it('"Copy this line\'s value" shows its shortcut as the palette hint, per platform', () => {
    const copy = COMMANDS.find((command) => command.id === 'line.copyValue')
    expect(copy?.hint?.(makeContext({ apple: true }))).toBe('⇧⌘C')
    expect(copy?.hint?.(makeContext({ apple: false }))).toBe('Ctrl+Shift+C')
  })

  it('old defect 9: on an empty sheet ⌘. leaves the (hidden) summary preference alone', () => {
    expect(matchShortcut(key('.', { meta: true }), COMMANDS, makeContext({ sheetHasContent: false }))).toBeNull()
    expect(matchShortcut(key('.', { meta: true }), COMMANDS, makeContext())?.id).toBe('summary.toggle')
  })

  it('a command whose `when` is false does not answer its shortcut', () => {
    expect(matchShortcut(key('k', { meta: true }), COMMANDS, makeContext({ overlay: 'palette' }))).toBeNull()
  })
})

describe('matchRanges', () => {
  it('matchRanges finds a case-insensitive run and returns [] for no match', () => {
    expect(matchRanges('Export sheet as CSV', 'exp')).toEqual([[0, 3]])
    expect(matchRanges('// shared expenses, split evenly', 'EXP')).toEqual([[10, 13]])
    expect(matchRanges('New sheet', 'exp')).toEqual([])
    expect(matchRanges('New sheet', '   ')).toEqual([])
    // An occurrence that starts a word wins over an earlier one inside a word.
    expect(matchRanges('Export sheet as HTML', 'h')).toEqual([[16, 17]])
  })
})

describe('searchPalette', () => {
  const sources = { commands: COMMANDS, sheets: SHEETS, functions: FUNCTION_CATALOG }

  it('query "exp" returns the four export actions, the Expense sheet by name, Lisbon by body, and exp(x)', () => {
    const results = searchPalette('exp', sources, makeContext())

    expect(results.actions.map((row) => row.command.title)).toEqual([
      'Export sheet as CSV',
      'Export sheet as JSON',
      'Export sheet as HTML',
      'Export all sheets as a backup',
    ])
    expect(results.actions.map((row) => row.ranges)).toEqual([[[0, 3]], [[0, 3]], [[0, 3]], [[0, 3]]])
    expect(results.actions[0].command.hint?.(makeContext())).toBe('Kitchen remodel')
    expect(results.actions[3].command.hint?.(makeContext())).toBe('6 sheets')

    expect(results.sheets).toHaveLength(2)
    const [expense, lisbon] = results.sheets
    expect(expense.sheet.name).toBe('Expense report Q3')
    expect(expense.match).toBe('name')
    expect(expense.ranges).toEqual([[0, 3]])
    expect(expense.snippet).toBeNull()
    expect(lisbon.sheet.name).toBe('Lisbon trip')
    expect(lisbon.match).toBe('body')
    expect(lisbon.ranges).toEqual([])
    expect(lisbon.snippet).toBe('// shared expenses, split evenly')
    expect(lisbon.snippetRanges).toEqual([[10, 13]])

    expect(results.insert.map((row) => row.fn.signature)).toEqual(['exp(x)'])
    expect(results.insert[0].fn.description).toBe('e raised to the power of x')
    expect(results.insert[0].ranges).toEqual([[0, 3]])
  })

  it('an empty query lists every available action, the five newest sheets and no Insert group', () => {
    const results = searchPalette('', sources, makeContext({ overlay: 'palette' }))
    // Everything except palette.open is offered from inside the palette.
    expect(results.actions).toHaveLength(19)
    expect(results.actions.map((row) => row.command.id)).not.toContain('palette.open')
    expect(results.sheets.map((row) => row.sheet.id)).toEqual(['kitchen', 'budget', 'lisbon', 'expense', 'paint'])
    expect(results.insert).toEqual([])
  })

  it('a word-start match outranks a mid-word one; keywords match without a highlight', () => {
    const results = searchPalette('or', sources, makeContext({ overlay: 'palette' }))
    expect(results.actions.map((row) => row.command.id)).toEqual([
      // "or" as a word of its own
      'sheet.pin', // Pin or unpin this sheet
      'sidebar.toggle', // Show or hide the sidebar
      'summary.toggle', // Show or hide the summary
      // "or" inside a word (Export, Import, shortcuts) or only in a keyword (color)
      'sheet.export.csv',
      'sheet.export.json',
      'sheet.export.html',
      'sheets.exportAll',
      'theme.light',
      'theme.dark',
      'theme.auto',
      'shortcuts.show',
      'report.problem',
    ])
    expect(results.actions[0].ranges).toEqual([[4, 6]])

    const byKeyword = searchPalette('preferences', sources, makeContext())
    expect(byKeyword.actions.map((row) => row.command.id)).toEqual(['settings.open'])
    expect(byKeyword.actions[0].ranges).toEqual([])
  })

  it('the theme command for the current mode is not offered', () => {
    const themeIds = (themeMode?: 'light' | 'dark' | 'auto') =>
      searchPalette('theme', sources, makeContext({ themeMode })).actions.map((row) => row.command.id)
    expect(themeIds('dark')).toEqual(['theme.light', 'theme.auto'])
    expect(themeIds('light')).toEqual(['theme.dark', 'theme.auto'])
    expect(themeIds('auto')).toEqual(['theme.light', 'theme.dark'])
    // Mode unknown: all three.
    expect(themeIds()).toEqual(['theme.light', 'theme.dark', 'theme.auto'])
  })

  it('export actions are not offered on an empty sheet', () => {
    const results = searchPalette('exp', sources, makeContext({ sheetHasContent: false }))
    expect(results.actions.map((row) => row.command.id)).toEqual(['sheets.exportAll'])
  })
})

describe('command registry', () => {
  it('every command id is unique and every shortcut is unique', () => {
    expect(COMMANDS.length).toBe(20)

    const ids = COMMANDS.map((command) => command.id)
    expect(new Set(ids).size).toBe(ids.length)

    const chords = COMMANDS.flatMap((command) =>
      command.shortcut
        ? [`${command.shortcut.mod ? 'mod+' : ''}${command.shortcut.shift ? 'shift+' : ''}${command.shortcut.key.toLowerCase()}`]
        : [],
    )
    expect(chords).toHaveLength(8)
    expect(new Set(chords).size).toBe(chords.length)
  })

  it('each command runs exactly its own action', () => {
    const expectations: Array<[string, keyof CommandActions, unknown[]]> = [
      ['sheet.new', 'newSheet', []],
      ['sheet.filter', 'focusFilter', []],
      ['palette.open', 'openPalette', []],
      ['settings.open', 'openSettings', []],
      ['shortcuts.show', 'openSettings', ['shortcuts']],
      ['terms.show', 'showTerms', []],
      ['report.problem', 'reportProblem', []],
      ['summary.toggle', 'toggleSummary', []],
      ['sidebar.toggle', 'toggleSidebar', []],
      ['sheet.export.csv', 'exportSheet', ['csv']],
      ['sheet.export.json', 'exportSheet', ['json']],
      ['sheet.export.html', 'exportSheet', ['html']],
      ['sheets.exportAll', 'exportAll', []],
      ['sheet.pin', 'togglePin', []],
      ['sheet.delete', 'deleteSheet', []],
      ['theme.light', 'setTheme', ['light']],
      ['theme.dark', 'setTheme', ['dark']],
      ['theme.auto', 'setTheme', ['auto']],
      ['line.copyValue', 'copyLineValue', []],
    ]
    expect(expectations).toHaveLength(19)
    for (const [id, action, args] of expectations) {
      const ctx = makeContext()
      const command = COMMANDS.find((candidate) => candidate.id === id)
      expect(command, id).toBeDefined()
      void command?.run(ctx)
      expect(ctx.actions[action], id).toHaveBeenCalledTimes(1)
      expect(ctx.actions[action], id).toHaveBeenCalledWith(...args)
    }
  })

  it('hides "Report a problem" when the build cannot send reports, and shows it otherwise', () => {
    const report = COMMANDS.find((command) => command.id === 'report.problem')!
    expect(report.when?.(makeContext({ reportAvailable: false }))).toBe(false)
    expect(report.when?.(makeContext({ reportAvailable: true }))).toBe(true)
    expect(report.when?.(makeContext())).toBe(true)
  })

  it('formats shortcuts for Apple and other platforms', () => {
    expect(formatShortcut({ key: 'k', mod: true }, true)).toBe('⌘K')
    expect(formatShortcut({ key: ',', mod: true }, true)).toBe('⌘,')
    expect(formatShortcut({ key: 'k', mod: true }, false)).toBe('Ctrl+K')
  })
})

describe('buildCommandContext', () => {
  it('tells the palette which theme is chosen, so it can hide that command', async () => {
    const { buildCommandContext } = await import('../../src/state/commandContext')
    const { useThemeStore } = await import('../../src/state/themeStore')
    const actions = makeContext().actions
    useThemeStore.setState({ mode: 'dark' })
    expect(buildCommandContext(actions).themeMode).toBe('dark')
    useThemeStore.setState({ mode: 'light' })
    expect(buildCommandContext(actions).themeMode).toBe('light')
  })
})
