import clsx from 'clsx'
import { flushSync } from 'react-dom'
import type { CommandActions } from '../lib/commands'
import { deriveSheetTitle, UNTITLED } from '../lib/sheetText'
import { shortcutLabel } from '../state/commandContext'
import { selectBooting, useDocumentStore } from '../state/documentStore'
import { useSheetsStore } from '../state/sheetsStore'
import { useUiStore } from '../state/uiStore'
import { ChevronDownIcon, DownloadIcon, MoreIcon, SidebarIcon, StarIcon, TrashIcon } from './icons'
import { SummaryIcon } from './icons'
import { Menu } from './Menu'
import type { MenuItem } from './Menu'
import { MagnifierIcon } from './icons'
import { isApplePlatform } from '../state/commandContext'

/**
 * The sheet header (D5-D8; Main, NewSheet and Focus artboards).
 *
 * Left: the live title from the first `# heading` (a muted "Untitled" when
 * there is none) and the pin toggle; with the sidebar hidden, the show-sidebar
 * button and the logo come first. Right: the ⌘K "Search or run a command"
 * button, Export (CSV, JSON, HTML) (hidden on an empty sheet where there is
 * nothing to export), the summary-panel toggle (⌘.), then the More menu.
 */
export function SheetHeader({ actions }: { actions: CommandActions }) {
  const title = useDocumentStore((state) => deriveSheetTitle(state.content))
  // No title until the boot load has chosen the sheet (never a flash of "Untitled").
  const booting = useDocumentStore(selectBooting)
  const empty = useDocumentStore((state) => state.content.trim() === '')
  const sheetId = useDocumentStore((state) => state.sheetId)
  const pinned = useSheetsStore((state) => state.sheets.some((sheet) => sheet.id === sheetId && sheet.favorite === true))
  const sidebarHidden = useUiStore((state) => state.sidebarHidden)
  // Pressed means the panel is on screen. An empty sheet shows no panel, so
  // the button is off and disabled there: a press would only flip a
  // preference nobody can see (the panel comes back with the first value).
  const summaryOpen = useUiStore((state) => state.summaryOpen)
  const summaryShown = summaryOpen && !empty

  const exportItems: MenuItem[] = [
    { id: 'csv', label: 'CSV', hint: 'for spreadsheets', onSelect: () => actions.exportSheet('csv') },
    { id: 'json', label: 'JSON', hint: 'raw data', onSelect: () => actions.exportSheet('json') },
    { id: 'html', label: 'HTML', hint: 'web page', onSelect: () => actions.exportSheet('html') },
  ]

  const moreItems: MenuItem[] = [
    {
      id: 'delete',
      label: 'Delete sheet',
      icon: <TrashIcon size={13} strokeWidth={2} />,
      danger: true,
      separated: true,
      onSelect: () => void actions.deleteSheet(),
    },
  ]

  return (
    <header className={clsx('sheet-header', sidebarHidden && 'with-logo')}>
      {sidebarHidden && (
        <>
          <button
            type="button"
            className="icon-button header-icon-button show-sidebar-button"
            aria-label="Show sidebar"
            title={`Show sidebar (${shortcutLabel('sidebar.toggle')})`}
            onClick={() => {
              // This button goes when the sidebar comes back: focus its Hide button.
              flushSync(() => actions.toggleSidebar())
              document.querySelector<HTMLElement>('.sidebar .hide-sidebar-button')?.focus()
            }}
          >
            <SidebarIcon />
          </button>
          <img className="app-logo header-logo" src={`${import.meta.env.BASE_URL}logo-192.png`} alt="" width={22} height={22} />
        </>
      )}
      <h1 className={clsx('sheet-title', title === null && 'untitled')}>{booting ? '' : (title ?? UNTITLED)}</h1>
      <button
        type="button"
        className={clsx('icon-button pin-button', pinned && 'pinned')}
        aria-label="Pin sheet"
        aria-pressed={pinned}
        title={pinned ? 'Unpin sheet' : 'Pin sheet'}
        onClick={() => actions.togglePin()}
      >
        <StarIcon filled={pinned} />
      </button>

      <div className="sheet-header-spacer" />

      <button
        type="button"
        className="header-button command-button"
        aria-haspopup="dialog"
        aria-keyshortcuts={isApplePlatform() ? 'Meta+K' : 'Control+K'}
        onClick={() => actions.openPalette()}
      >
        <MagnifierIcon />
        <span className="command-button-label">Search or run a command</span>
        <kbd className="kbd-hint">{shortcutLabel('palette.open')}</kbd>
      </button>
      {empty ? null : (
        <Menu
          className="export-menu"
          label="Export this sheet"
          items={exportItems}
          buttonClassName="header-button"
          button={
            <>
              <DownloadIcon />
              <span>Export</span>
              <ChevronDownIcon />
            </>
          }
        />
      )}
      <button
        type="button"
        className="icon-button header-icon-button summary-toggle"
        aria-label="Summary panel"
        aria-pressed={summaryShown}
        // aria-disabled, not disabled: it stays focusable and its tooltip shows.
        aria-disabled={empty}
        title={
          empty
            ? 'Nothing to summarise yet'
            : `${summaryShown ? 'Hide' : 'Show'} the summary (${shortcutLabel('summary.toggle')})`
        }
        onClick={() => {
          if (!empty) actions.toggleSummary()
        }}
      >
        <SummaryIcon />
      </button>
      <Menu
        className="more-menu"
        label="Sheet actions"
        items={moreItems}
        buttonClassName="icon-button header-icon-button"
        buttonLabel="More sheet actions"
        button={<MoreIcon />}
      />
    </header>
  )
}
