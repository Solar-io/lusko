import { useEffect, useId, useMemo, useRef, useState } from 'react'
import type { ChangeEvent, KeyboardEvent, ReactNode, RefObject } from 'react'
import clsx from 'clsx'
import { useDocumentStore } from '../state/documentStore'
import { useSheetsStore } from '../state/sheetsStore'
import { shortcutLabel } from '../state/commandContext'
import { buildSheetList } from '../lib/sheetList'
import { matchLine } from '../lib/commands'
import type { SheetListRow } from '../lib/sheetList'
import { sheetNameFor } from '../lib/sheetText'
import { formatRelativeTime } from '../lib/relativeTime'
import { saveStatus } from '../lib/saveStatus'
import type { SaveState } from '../lib/saveStatus'
import { useNow } from '../hooks/useNow'
import { GearIcon, MagnifierIcon, PlusIcon, SidebarIcon } from './icons'
import { Highlight } from './Highlight'

type SidebarProps = {
  /**
   * `desktop`: the 268px sidebar beside the editor (Main artboard).
   * `phone`: the full-screen sheet list (M6; MobileSheets artboard).
   */
  variant?: 'desktop' | 'phone'
  /** The filter input, so ⌘F can focus it from anywhere */
  filterRef: RefObject<HTMLInputElement | null>
  settingsOpen: boolean
  onNewSheet: () => void
  onOpenSheet: (id: string) => void
  /** Desktop: the hide-sidebar button */
  onHide: () => void
  onOpenSettings: () => void
  /** Escape in an empty filter hands focus back to the editor */
  onLeaveFilter: () => void
  /** Phone: the saved line under New sheet (the desktop has the status bar) */
  saveState?: SaveState
  online?: boolean
}

/**
 * The sheet sidebar (D1-D4; Main artboard): logo and hide button, New sheet,
 * the filter, the Pinned and Recent groups, and Settings.
 *
 * On a phone the same list is the full-screen sheet list (M6; MobileSheets
 * artboard): a "Sheets" header with Settings, the search, Pinned and Recent,
 * then New sheet and whether everything is saved. Its layout is the phone
 * `@media` block in index.css.
 *
 * Rows are drawn from `buildSheetList(...).flat` split at the pinned count,
 * and ↑↓ / Enter in the filter walk that same `flat` array, so what is
 * highlighted is always what opens. The open sheet is shown as it is in the
 * editor right now (name, preview, filter matches), not as it was last saved.
 */
export function Sidebar(props: SidebarProps) {
  const { filterRef } = props
  const phone = props.variant === 'phone'
  const sheets = useSheetsStore((state) => state.sheets)
  const openId = useDocumentStore((state) => state.sheetId)
  const openContent = useDocumentStore((state) => state.content)

  const [query, setQuery] = useState('')
  /** Keyboard highlight in `flat`; null until the filter is typed in or ↑↓ is pressed */
  const [highlight, setHighlight] = useState<number | null>(null)
  const listRef = useRef<HTMLElement>(null)
  const now = useNow()
  // Row ids, so the filter can name the highlighted row to assistive tech
  // (`aria-activedescendant`) while focus stays in the field, as the palette does.
  const listId = useId()
  const rowId = (flatIndex: number) => `${listId}-row-${flatIndex}`

  // Every row is named by its first `#` line, like the open sheet.
  const liveSheets = useMemo(
    () =>
      sheets.map((sheet) => {
        const content = sheet.id === openId ? openContent : sheet.content
        return { ...sheet, content, name: sheetNameFor(content) }
      }),
    [sheets, openId, openContent],
  )
  const list = useMemo(() => buildSheetList(liveSheets, query), [liveSheets, query])
  const filtering = query.trim() !== ''
  const highlighted = highlight === null || list.flat.length === 0 ? null : Math.min(highlight, list.flat.length - 1)

  // Keep the highlighted row on screen as ↑↓ walks past the fold.
  useEffect(() => {
    if (highlighted === null) return
    listRef.current
      ?.querySelector<HTMLElement>(`[data-flat-index="${highlighted}"]`)
      ?.scrollIntoView?.({ block: 'nearest' })
  }, [highlighted])

  const onQueryChange = (event: ChangeEvent<HTMLInputElement>) => {
    const next = event.target.value
    setQuery(next)
    setHighlight(next.trim() === '' ? null : 0)
  }

  const open = (id: string) => {
    setQuery('')
    setHighlight(null)
    props.onOpenSheet(id)
  }

  const onFilterKeyDown = (event: KeyboardEvent<HTMLInputElement>) => {
    const last = list.flat.length - 1
    if (event.key === 'ArrowDown') {
      event.preventDefault()
      if (last >= 0) setHighlight(highlighted === null ? 0 : Math.min(highlighted + 1, last))
    } else if (event.key === 'ArrowUp') {
      event.preventDefault()
      if (last >= 0) setHighlight(highlighted === null ? 0 : Math.max(highlighted - 1, 0))
    } else if (event.key === 'Enter') {
      event.preventDefault()
      const row = highlighted === null ? undefined : list.flat[highlighted]
      if (row) open(row.sheet.id)
    } else if (event.key === 'Escape') {
      event.preventDefault()
      if (query !== '') {
        setQuery('')
        setHighlight(null)
      } else {
        props.onLeaveFilter()
      }
    }
  }

  const renderRow = (row: SheetListRow, flatIndex: number) => {
    const { sheet } = row
    const active = sheet.id === openId
    let detail: ReactNode = null
    const matched = row.match === 'body' ? matchLine(sheet.content, query) : null
    if (matched) {
      // A body match shows the line that matched, in place of the preview.
      detail = (
        <span className="sheet-row-preview">
          <Highlight text={matched} query={query} />
        </span>
      )
    } else if (row.preview !== '') {
      detail = <span className="sheet-row-preview">{row.preview}</span>
    } else if (sheet.content.trim() === '') {
      detail = <span className="sheet-row-preview empty">Empty sheet</span>
    }
    return (
      <button
        key={sheet.id}
        type="button"
        className={clsx('sheet-row', active && 'active', highlighted === flatIndex && 'highlighted')}
        aria-current={active ? 'true' : undefined}
        data-sheet-id={sheet.id}
        data-flat-index={flatIndex}
        id={rowId(flatIndex)}
        onClick={() => open(sheet.id)}
      >
        <span className="sheet-row-bar" aria-hidden />
        <span className="sheet-row-main">
          <span className="sheet-row-name">
            {row.match === 'name' ? <Highlight text={sheet.name} query={query} /> : sheet.name}
          </span>
          {detail}
        </span>
        <span className="sheet-row-time">{formatRelativeTime(sheet.updatedAt, now)}</span>
      </button>
    )
  }

  const groups = [
    { id: 'pinned', label: 'Pinned', rows: list.pinned, offset: 0 },
    { id: 'recent', label: 'Recent', rows: list.recent, offset: list.pinned.length },
  ]

  const filterInput = (
    <input
      ref={filterRef}
      type="text"
      className="sidebar-filter-input"
      aria-label={phone ? 'Search sheets' : 'Filter sheets'}
      placeholder={phone ? 'Search sheets' : 'Filter sheets'}
      autoComplete="off"
      spellCheck={false}
      enterKeyHint={phone ? 'search' : undefined}
      aria-controls={listId}
      aria-activedescendant={highlighted === null ? undefined : rowId(highlighted)}
      value={query}
      onChange={onQueryChange}
      onKeyDown={onFilterKeyDown}
    />
  )

  const sheetList = (
    <nav className="sidebar-list" aria-label="Sheet list" id={listId} ref={listRef}>
      {groups.map((group) =>
        group.rows.length === 0 ? null : (
          <section key={group.id} className="sidebar-group" aria-labelledby={`sidebar-group-${group.id}`}>
            <h2 className="sidebar-group-label" id={`sidebar-group-${group.id}`}>
              <span>{group.label}</span>
              <span className="sidebar-group-count">{group.rows.length}</span>
            </h2>
            {group.rows.map((row, index) => renderRow(row, group.offset + index))}
          </section>
        ),
      )}
      {filtering && list.flat.length === 0 && (
        <p className="sidebar-empty">No sheet has “{query.trim()}” in its name or text.</p>
      )}
    </nav>
  )

  if (phone) {
    const save = saveStatus(props.saveState ?? 'saved', props.online ?? true)
    return (
      <aside className="sidebar sidebar-phone" aria-label="Sheets">
        <header className="sheets-head">
          <img className="app-logo sheets-logo" src={`${import.meta.env.BASE_URL}logo-192.png`} alt="" width={26} height={26} />
          <h1 className="sheets-title">Sheets</h1>
          <button
            type="button"
            className="app-bar-button"
            aria-label="Settings"
            aria-haspopup="dialog"
            aria-expanded={props.settingsOpen}
            onClick={props.onOpenSettings}
          >
            <GearIcon size={20} />
          </button>
        </header>
        <label className="sidebar-filter sheets-search">
          <MagnifierIcon size={16} className="sidebar-filter-icon" />
          {filterInput}
        </label>
        {sheetList}
        <div className="sheets-foot">
          <button type="button" className="primary-button sheets-new" onClick={props.onNewSheet}>
            <PlusIcon size={16} strokeWidth={2.4} />
            <span>New sheet</span>
          </button>
          <div className={clsx('sheets-saved', `status-save-${save.dot}`)} role="status">
            <span className="status-dot" aria-hidden />
            <span className="status-save-label">{save.label}</span>
          </div>
        </div>
      </aside>
    )
  }

  return (
    <aside className="sidebar" aria-label="Sheets">
      <div className="sidebar-head">
        <img className="app-logo" src={`${import.meta.env.BASE_URL}logo-192.png`} alt="" width={22} height={22} />
        <span className="sidebar-app-name">JotCalc</span>
        <button
          type="button"
          className="icon-button hide-sidebar-button"
          aria-label="Hide sidebar"
          title={`Hide sidebar (${shortcutLabel('sidebar.toggle')})`}
          onClick={props.onHide}
        >
          <SidebarIcon />
        </button>
      </div>

      <div className="sidebar-actions">
        <button type="button" className="new-sheet-button" onClick={props.onNewSheet}>
          <PlusIcon />
          <span className="new-sheet-label">New sheet</span>
          <kbd className="kbd-hint">{shortcutLabel('sheet.new')}</kbd>
        </button>
        <label className="sidebar-filter">
          <MagnifierIcon className="sidebar-filter-icon" />
          {filterInput}
          <kbd className="kbd-hint">{shortcutLabel('sheet.filter')}</kbd>
        </label>
      </div>

      {sheetList}

      <div className="sidebar-foot">
        <button
          type="button"
          className="settings-row"
          aria-haspopup="dialog"
          aria-expanded={props.settingsOpen}
          onClick={props.onOpenSettings}
        >
          <GearIcon />
          <span className="settings-row-label">Settings</span>
          <kbd className="kbd-hint">{shortcutLabel('settings.open')}</kbd>
        </button>
      </div>
    </aside>
  )
}
