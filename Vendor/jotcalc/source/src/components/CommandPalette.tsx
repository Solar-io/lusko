import { useId, useLayoutEffect, useMemo, useRef, useState } from 'react'
import type { ChangeEvent, KeyboardEvent, ReactNode } from 'react'
import { flushSync } from 'react-dom'
import clsx from 'clsx'
import { COMMANDS, searchPalette } from '../lib/commands'
import type { Command, CommandActions, MatchRange, PaletteInsertRow, PaletteSheetRow } from '../lib/commands'
import { FUNCTION_CATALOG } from '../lib/functionCatalog'
import type { FunctionEntry } from '../lib/functionCatalog'
import { formatRelativeTime } from '../lib/relativeTime'
import { sheetNameFor } from '../lib/sheetText'
import { buildCommandContext } from '../state/commandContext'
import { useDocumentStore } from '../state/documentStore'
import { useSheetsStore } from '../state/sheetsStore'
import { useUiStore } from '../state/uiStore'
import { useNow } from '../hooks/useNow'
import { Dialog } from './Dialog'
import { HighlightRanges } from './Highlight'
import {
  AutoThemeIcon,
  BackupIcon,
  DownloadIcon,
  FunctionIcon,
  GearIcon,
  KeyboardIcon,
  MagnifierIcon,
  MoonIcon,
  PlusIcon,
  ReleaseNotesIcon,
  SheetIcon,
  SidebarIcon,
  StarIcon,
  SunIcon,
  TrashIcon,
} from './icons'

type CommandPaletteProps = {
  open: boolean
  /** The same actions the header menus, the sidebar and the shortcuts call */
  actions: CommandActions
  onOpenSheet: (id: string) => void
  /** Insert typed text at the editor's caret (LedgerApi.insert) */
  onInsert: (text: string) => void
  /** The editor: focus goes back to it, caret and all, when the palette closes */
  editorElement: () => HTMLElement | null
}

type Row =
  | { kind: 'action'; key: string; command: Command; ranges: MatchRange[] }
  | { kind: 'sheet'; key: string; row: PaletteSheetRow }
  | { kind: 'insert'; key: string; row: PaletteInsertRow }

type Group = { id: 'actions' | 'sheets' | 'insert'; label: string; rows: Row[]; offset: number }

/** The summary panel toggle (Main artboard header): a window with its right pane ruled off. */
function SummaryToggleIcon() {
  return (
    <svg width={15} height={15} viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth={2} strokeLinecap="round" strokeLinejoin="round" aria-hidden>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M15 4v16" />
    </svg>
  )
}

const ICON = 15

function actionIcon(id: string): ReactNode {
  if (id.startsWith('sheet.export.')) return <DownloadIcon size={ICON} />
  switch (id) {
    case 'sheets.exportAll':
      return <BackupIcon size={ICON} />
    case 'sheet.new':
      return <PlusIcon size={ICON} />
    case 'sheet.filter':
      return <MagnifierIcon size={ICON} />
    case 'sheet.pin':
      return <StarIcon size={ICON} strokeWidth={2} />
    case 'sheet.delete':
      return <TrashIcon size={ICON} strokeWidth={2} />
    case 'theme.light':
      return <SunIcon size={ICON} />
    case 'theme.dark':
      return <MoonIcon size={ICON} />
    case 'theme.auto':
      return <AutoThemeIcon size={ICON} />
    case 'sidebar.toggle':
      return <SidebarIcon size={ICON} />
    case 'summary.toggle':
      return <SummaryToggleIcon />
    case 'settings.open':
      return <GearIcon size={ICON} />
    case 'shortcuts.show':
      return <KeyboardIcon size={ICON} />
    case 'whats-new.show':
      return <ReleaseNotesIcon size={ICON} />
    default:
      return <MagnifierIcon size={ICON} />
  }
}

/**
 * What an Insert result types at the caret: the name and its opening bracket,
 * so the next keys are the arguments (the unclosed bracket reads as "still
 * typing", not as an error). A function without arguments goes in whole.
 */
function insertionFor(fn: FunctionEntry): string {
  return fn.signature.endsWith('()') ? `${fn.name}()` : `${fn.name}(`
}

/**
 * The command palette (P1-P5; Palette and PaletteLight artboards). ⌘K and the
 * header's "Search or run a command" button open it.
 *
 * One query searches three groups (lib/commands.ts `searchPalette`): Actions
 * from the command registry, Sheets by name or by a line of their text, and
 * functions to Insert. An empty query shows every action and the five newest
 * sheets. Focus never leaves the search field: ↑↓ move the highlight
 * (`aria-activedescendant`), ↵ runs it, Esc closes and hands the keyboard back
 * to the editor with its caret where it was.
 */
export function CommandPalette({ open, ...props }: CommandPaletteProps) {
  // Mounted only while open, so every opening starts with an empty query.
  if (!open) return null
  return <PalettePanel {...props} />
}

function PalettePanel({ actions, onOpenSheet, onInsert, editorElement }: Omit<CommandPaletteProps, 'open'>) {
  const [query, setQuery] = useState('')
  const [selected, setSelected] = useState(0)
  const inputRef = useRef<HTMLInputElement>(null)
  const listRef = useRef<HTMLDivElement>(null)
  const listId = useId()
  const now = useNow()

  // Sheets as the sidebar shows them: named by their first `#` line, the open
  // one as it is in the editor right now.
  const sheets = useSheetsStore((state) => state.sheets)
  const openId = useDocumentStore((state) => state.sheetId)
  const openContent = useDocumentStore((state) => state.content)
  const liveSheets = useMemo(
    () =>
      sheets.map((sheet) => {
        const content = sheet.id === openId ? openContent : sheet.content
        return { ...sheet, content, name: sheetNameFor(content) }
      }),
    [sheets, openId, openContent],
  )

  const context = buildCommandContext(actions)
  // Every registry command, including those whose shortcut is not bound yet:
  // the palette is where an action can always be found.
  const results = searchPalette(query, { commands: COMMANDS, sheets: liveSheets, functions: FUNCTION_CATALOG }, context)

  const groups: Group[] = []
  let offset = 0
  const addGroup = (id: Group['id'], label: string, rows: Row[]) => {
    if (rows.length === 0) return
    groups.push({ id, label, rows, offset })
    offset += rows.length
  }
  addGroup(
    'actions',
    'Actions',
    results.actions.map((row) => ({ kind: 'action', key: row.command.id, command: row.command, ranges: row.ranges })),
  )
  addGroup(
    'sheets',
    'Sheets',
    results.sheets.map((row) => ({ kind: 'sheet', key: row.sheet.id, row })),
  )
  addGroup(
    'insert',
    'Insert',
    results.insert.map((row) => ({ kind: 'insert', key: row.fn.name, row })),
  )
  const flat = groups.flatMap((group) => group.rows)
  const active = flat.length === 0 ? -1 : Math.min(selected, flat.length - 1)
  const optionId = (index: number) => `${listId}-option-${index}`

  // Keep the highlighted row in view; the first row brings its group label with it.
  useLayoutEffect(() => {
    const list = listRef.current
    if (!list || active < 0) return
    if (active === 0) {
      list.scrollTop = 0
      return
    }
    list.querySelector<HTMLElement>('[aria-selected="true"]')?.scrollIntoView?.({ block: 'nearest' })
  }, [active, query])

  const close = () => useUiStore.getState().closeOverlay()

  const run = (row: Row) => {
    // Close first, synchronously. While the palette is modal the page behind
    // it is inert: the editor could not take the caret for an Insert, and an
    // action that moves focus itself (the sheet filter, a new sheet) has to
    // come after the palette has handed focus back.
    flushSync(close)
    if (row.kind === 'action') void row.command.run(buildCommandContext(actions))
    else if (row.kind === 'sheet') onOpenSheet(row.row.sheet.id)
    else onInsert(insertionFor(row.row.fn))
  }

  const move = (step: number) => {
    if (flat.length === 0) return
    setSelected((active + step + flat.length) % flat.length)
  }

  const onKeyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    if (event.nativeEvent.isComposing) return
    if (event.key === 'ArrowDown') {
      event.preventDefault()
      move(1)
    } else if (event.key === 'ArrowUp') {
      event.preventDefault()
      move(-1)
    } else if (event.key === 'Enter') {
      // Prevented so the key never reaches the editor that takes focus next.
      event.preventDefault()
      const row = flat[active]
      if (row) run(row)
    }
  }

  const onQueryChange = (event: ChangeEvent<HTMLInputElement>) => {
    setQuery(event.target.value)
    setSelected(0)
  }

  const renderRow = (row: Row, index: number) => {
    const isActive = index === active
    let icon: ReactNode
    let body: ReactNode
    if (row.kind === 'action') {
      const hint = row.command.hint?.(context)
      icon = actionIcon(row.command.id)
      body = (
        <>
          <span className="palette-row-title">
            <HighlightRanges text={row.command.title} ranges={row.ranges} />
          </span>
          {hint && <span className="palette-row-hint">{hint}</span>}
        </>
      )
    } else if (row.kind === 'sheet') {
      const { sheet, ranges, snippet, snippetRanges } = row.row
      icon = <SheetIcon size={ICON} />
      body = (
        <>
          <span className={clsx('palette-row-title', snippet !== null && 'with-snippet')}>
            <HighlightRanges text={sheet.name} ranges={ranges} />
          </span>
          {snippet !== null && (
            <span className="palette-row-snippet">
              <HighlightRanges text={snippet} ranges={snippetRanges} />
            </span>
          )}
          <span className="palette-row-hint">{formatRelativeTime(sheet.updatedAt, now)}</span>
        </>
      )
    } else {
      const { fn, ranges } = row.row
      icon = <FunctionIcon size={ICON} />
      body = (
        <>
          <span className="palette-row-code">
            <HighlightRanges text={fn.signature} ranges={ranges} />
          </span>
          <span className="palette-row-note">{fn.description}</span>
        </>
      )
    }
    return (
      <div
        key={`${row.kind}:${row.key}`}
        id={optionId(index)}
        role="option"
        aria-selected={isActive}
        className={clsx('palette-row', isActive && 'selected')}
        // The search field keeps focus through a click.
        onMouseDown={(event) => event.preventDefault()}
        onMouseMove={() => {
          if (!isActive) setSelected(index)
        }}
        onClick={() => run(row)}
      >
        <span className="palette-row-icon">{icon}</span>
        {body}
        {isActive && (
          <kbd className="palette-enter" aria-hidden>
            ↵
          </kbd>
        )}
      </div>
    )
  }

  return (
    <Dialog
      label="Command palette"
      className="palette-dialog"
      onClose={close}
      initialFocusRef={inputRef}
      returnFocus={editorElement}
    >
      <label className="palette-search">
        <MagnifierIcon size={16} />
        <input
          ref={inputRef}
          type="text"
          className="palette-input"
          role="combobox"
          aria-label="Search or run a command"
          aria-expanded="true"
          aria-controls={listId}
          aria-autocomplete="list"
          aria-activedescendant={active >= 0 ? optionId(active) : undefined}
          placeholder="Search or run a command"
          autoComplete="off"
          spellCheck={false}
          value={query}
          onChange={onQueryChange}
          onKeyDown={onKeyDown}
        />
        <kbd className="palette-esc" aria-hidden>
          esc
        </kbd>
      </label>

      <div className="palette-results" id={listId} role="listbox" aria-label="Results" ref={listRef}>
        {groups.map((group) => (
          <div key={group.id} role="group" aria-labelledby={`${listId}-${group.id}`} className="palette-group">
            <div id={`${listId}-${group.id}`} className="palette-group-label" role="presentation">
              {group.label}
            </div>
            {group.rows.map((row, index) => renderRow(row, group.offset + index))}
          </div>
        ))}
      </div>
      {flat.length === 0 && (
        <p className="palette-empty" role="status">
          Nothing matches “{query.trim()}”.
        </p>
      )}

      <div className="palette-foot" aria-hidden>
        <span>↑↓ move</span>
        <span>↵ run</span>
        <span>esc close</span>
      </div>
    </Dialog>
  )
}
