import type { Failure } from '../lib/failure'
import { exportAll } from '../state/sheetSession'
import { useUiStore } from '../state/uiStore'

const openLog = () => useUiStore.getState().openOverlay('app-log')

/** In place of the app when the sheets can't be opened: why, and what to do. */
export function BootFailure({ why, next }: Failure) {
  return (
    <main className="boot-failure">
      <h1 className="settings-title">JotCalc couldn't open your sheets</h1>
      <p role="alert">
        {why} {next}
      </p>
      <p>Nothing has been deleted.</p>
      <div className="dialog-actions">
        <button type="button" className="primary-button" onClick={() => window.location.reload()}>
          Reload
        </button>
        <button type="button" className="dialog-button" onClick={openLog}>
          App log
        </button>
        <button type="button" className="dialog-button" onClick={() => useUiStore.getState().openOverlay('start-clean')}>
          Start clean…
        </button>
      </div>
    </main>
  )
}

/** Above the status bar while the open sheet can't be saved. */
export function SaveFailedNotice({ why, next }: Failure) {
  return (
    <div className="update-notice folder-backup-notice" role="alert">
      <span>
        Couldn't save on this device. {why} Export a backup to keep your latest changes. {next}
      </span>
      <button type="button" className="update-notice-button" onClick={exportAll}>
        Export all…
      </button>
      <button type="button" className="update-notice-button quiet" onClick={openLog}>
        App log
      </button>
    </div>
  )
}
