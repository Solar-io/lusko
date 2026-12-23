import clsx from 'clsx'
import type { CommandActions } from '../lib/commands'
import { deriveSheetTitle, UNTITLED } from '../lib/sheetText'
import { selectBooting, useDocumentStore } from '../state/documentStore'
import { useSheetsStore } from '../state/sheetsStore'
import { DownloadIcon, MagnifierIcon, MoreIcon, SheetsMenuIcon, StarIcon, TrashIcon } from './icons'
import { Menu } from './Menu'
import type { MenuItem } from './Menu'

type MobileAppBarProps = {
  actions: CommandActions
  /** Show the full-screen sheet list */
  onOpenSheets: () => void
}

/**
 * The phone app bar (M2; MobileEditor artboard, top): the sheet list, the live
 * title, search / run a command, and More.
 *
 * The phone has no header row of its own for pin and export, so More carries
 * every sheet action the desktop header spreads over its buttons: pin, the
 * three exports (not on an empty sheet) and delete.
 */
export function MobileAppBar({ actions, onOpenSheets }: MobileAppBarProps) {
  const title = useDocumentStore((state) => deriveSheetTitle(state.content))
  // No title until the boot load has chosen the sheet (never a flash of "Untitled").
  const booting = useDocumentStore(selectBooting)
  const empty = useDocumentStore((state) => state.content.trim() === '')
  const sheetId = useDocumentStore((state) => state.sheetId)
  const pinned = useSheetsStore((state) => state.sheets.some((sheet) => sheet.id === sheetId && sheet.favorite === true))

  const exportItems: MenuItem[] = empty
    ? []
    : [
        { id: 'csv', label: 'Export as CSV', icon: <DownloadIcon />, separated: true, onSelect: () => actions.exportSheet('csv') },
        { id: 'json', label: 'Export as JSON', icon: <DownloadIcon />, onSelect: () => actions.exportSheet('json') },
        { id: 'html', label: 'Export as HTML', icon: <DownloadIcon />, onSelect: () => actions.exportSheet('html') },
      ]
  const items: MenuItem[] = [
    {
      id: 'pin',
      label: pinned ? 'Unpin sheet' : 'Pin sheet',
      icon: <StarIcon filled={pinned} size={13} strokeWidth={2} />,
      onSelect: () => actions.togglePin(),
    },
    ...exportItems,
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
    <header className="app-bar">
      <button type="button" className="app-bar-button app-bar-sheets" aria-label="Open sheets" onClick={onOpenSheets}>
        <SheetsMenuIcon />
      </button>
      <h1 className={clsx('app-bar-title', title === null && 'untitled')}>{booting ? '' : (title ?? UNTITLED)}</h1>
      <button
        type="button"
        className="app-bar-button"
        aria-label="Search or run a command"
        aria-haspopup="dialog"
        onClick={() => actions.openPalette()}
      >
        <MagnifierIcon size={19} />
      </button>
      <Menu
        className="app-bar-menu"
        label="Sheet actions"
        items={items}
        buttonClassName="app-bar-button"
        buttonLabel="More sheet actions"
        button={<MoreIcon size={19} />}
      />
    </header>
  )
}
