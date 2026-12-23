import { useId } from 'react'
import clsx from 'clsx'
import { folderBackupLines, folderBackupNotice } from '../lib/settingsText'
import { BACKUP_FILE_NAME } from '../services/folderBackup'
import {
  allowBackupFolder,
  chooseBackupFolder,
  turnOffFolderBackup,
  useFolderBackupStore,
} from '../state/folderBackupStore'

// The picker and the permission prompt need the click itself, so each button
// calls straight into the store with nothing awaited first.
const choose = () => void chooseBackupFolder()
const allow = () => void allowBackupFolder()
const turnOff = () => void turnOffFolderBackup()

/**
 * Settings > Data, "Back up to a folder": what the backup is doing and the
 * one or two buttons that change it. In a browser without the folder picker
 * the row stays, its button off, with a line that says why.
 */
export function FolderBackupRow({ now }: { now: number }) {
  const noteId = useId()
  const status = useFolderBackupStore((state) => state.status)
  const folderName = useFolderBackupStore((state) => state.folderName)
  const lastWrittenAt = useFolderBackupStore((state) => state.lastWrittenAt)
  const refused = useFolderBackupStore((state) => state.refused)
  const lines = folderBackupLines({ status, folderName, lastWrittenAt, refused, fileName: BACKUP_FILE_NAME }, now)

  const button = (label: string, onClick: () => void) => (
    <button type="button" className="dialog-button" onClick={onClick}>
      {label}
    </button>
  )

  // The folder action keeps the right-hand place Choose folder… had, so a
  // second click never lands on Turn off.
  let buttons
  if (status === 'unsupported') {
    buttons = (
      <button type="button" className="dialog-button" disabled aria-describedby={noteId}>
        Choose folder…
      </button>
    )
  } else if (status === 'off') {
    buttons = button('Choose folder…', choose)
  } else if (status === 'on') {
    buttons = (
      <>
        {button('Turn off', turnOff)}
        {button('Change folder…', choose)}
      </>
    )
  } else {
    buttons = (
      <>
        {button('Turn off', turnOff)}
        {status === 'paused' && !refused ? button('Allow', allow) : button('Choose folder…', choose)}
      </>
    )
  }

  return (
    <div className={clsx('settings-data-row folder-backup', status === 'unsupported' && 'unavailable')}>
      <div className="settings-data-text">
        <div className="settings-data-title folder-backup-title" aria-live="polite">
          <span className="folder-backup-name">{lines.title}</span>
          {lines.tag && <span className={clsx('settings-tag', lines.tag === 'Failed' && 'error')}>{lines.tag}</span>}
        </div>
        <div className="settings-data-note" id={noteId}>
          {lines.note}
        </div>
        {lines.detail && <div className="settings-data-note">{lines.detail}</div>}
      </div>
      {buttons}
    </div>
  )
}

/**
 * A quiet line over the status bar while the backup is stopped and needs the
 * user: paused until the browser's OK, or failing to write. The one click that
 * fixes it is here rather than only in Settings, so a backup never stops
 * unseen. Not now puts it away for this visit.
 */
export function FolderBackupNotice() {
  const status = useFolderBackupStore((state) => state.status)
  const folderName = useFolderBackupStore((state) => state.folderName)
  const dismissed = useFolderBackupStore((state) => state.noticeDismissed)
  if ((status !== 'paused' && status !== 'failed') || dismissed) return null
  return (
    <div className="update-notice folder-backup-notice" role="status">
      <span>{folderBackupNotice(status, folderName)}</span>
      <button type="button" className="update-notice-button" onClick={status === 'paused' ? allow : choose}>
        {status === 'paused' ? 'Allow' : 'Choose folder…'}
      </button>
      <button
        type="button"
        className="update-notice-button quiet"
        onClick={() => useFolderBackupStore.getState().dismissNotice()}
      >
        Not now
      </button>
    </div>
  )
}
