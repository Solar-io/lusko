import { useEffect, useRef, useState } from 'react'
import { failureReason } from '../lib/failure'
import { logEvent } from '../services/appLog'
import { hasUncopiedLegacyData } from '../services/legacyMigration'
import { startClean } from '../services/startClean'
import { exportAll } from '../state/sheetSession'
import { useSheetsStore } from '../state/sheetsStore'
import { Dialog } from './Dialog'
import { CloseIcon } from './icons'

type StartCleanDialogProps = {
  onClose: () => void
  returnFocus?: () => HTMLElement | null
}

/** The confirmation before Start clean, with the backup offered first. */
export function StartCleanDialog({ onClose, returnFocus }: StartCleanDialogProps) {
  const count = useSheetsStore((state) => state.sheets.length)
  const cancelRef = useRef<HTMLButtonElement>(null)
  const [busy, setBusy] = useState(false)
  const [failure, setFailure] = useState<string | null>(null)

  const [keepsEarlier, setKeepsEarlier] = useState(false)
  useEffect(() => {
    hasUncopiedLegacyData(localStorage).then(setKeepsEarlier, () => {})
  }, [])

  const erase = async () => {
    setBusy(true)
    try {
      await startClean()
      window.location.reload()
    } catch (error) {
      logEvent('error', 'Start clean failed:', error)
      const { why, next } = failureReason(error)
      setFailure(`Couldn't start clean. ${why} ${next}`)
      setBusy(false)
    }
  }

  return (
    <Dialog
      label="Start clean"
      className="whats-new-dialog"
      onClose={onClose}
      initialFocusRef={cancelRef}
      returnFocus={returnFocus}
    >
      <div className="whats-new-head">
        <div className="whats-new-title-row">
          <h2 className="settings-title">Start clean</h2>
          <button type="button" className="dialog-close" aria-label="Close start clean" onClick={onClose}>
            <CloseIcon />
          </button>
        </div>
      </div>

      <div className="settings-body disclaimer-body">
        <p className="disclaimer-term">
          This deletes every sheet and setting in this browser and forgets the backup folder. It cannot be undone. Close
          other JotCalc tabs first.
        </p>
        {keepsEarlier && (
          <p className="disclaimer-term">
            Sheets saved under the app's earlier name were never copied into JotCalc. They are the only copy, so they are
            kept.
          </p>
        )}
        {count > 0 ? (
          <>
            <p className="disclaimer-term">
              Export a backup first. Import… in Settings brings your sheets back from it.
            </p>
            <div>
              <button type="button" className="dialog-button" onClick={exportAll}>
                Export all…
              </button>
            </div>
          </>
        ) : (
          <p className="disclaimer-term">
            Your sheets couldn't be opened, so they can't be exported now. Afterwards you can import an earlier backup.
          </p>
        )}
        {failure && (
          <p className="disclaimer-term failure-text" role="alert">
            {failure}
          </p>
        )}
      </div>

      <div className="settings-foot">
        <button ref={cancelRef} type="button" className="dialog-button" onClick={onClose}>
          Cancel
        </button>
        <button type="button" className="dialog-button danger" disabled={busy} onClick={() => void erase()}>
          Delete everything
        </button>
      </div>
    </Dialog>
  )
}
