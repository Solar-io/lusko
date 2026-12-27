import { useState } from 'react'
import { appLogText, downloadAppLog } from '../services/appLog'
import { Dialog } from './Dialog'
import { CloseIcon } from './icons'

type AppLogDialogProps = {
  onClose: () => void
  returnFocus?: () => HTMLElement | null
}

/** Settings > About > App log: read it, copy it, download it. */
export function AppLogDialog({ onClose, returnFocus }: AppLogDialogProps) {
  const [text] = useState(appLogText)
  const [copied, setCopied] = useState<'yes' | 'failed' | null>(null)

  const copy = async () => {
    try {
      await navigator.clipboard.writeText(text)
      setCopied('yes')
    } catch {
      setCopied('failed')
    }
  }

  return (
    <Dialog label="App log" className="whats-new-dialog" onClose={onClose} returnFocus={returnFocus}>
      <div className="whats-new-head">
        <div className="whats-new-title-row">
          <h2 className="settings-title">App log</h2>
          <button type="button" className="dialog-close" aria-label="Close app log" onClick={onClose}>
            <CloseIcon />
          </button>
        </div>
      </div>

      <div className="settings-body disclaimer-body">
        <p className="disclaimer-light">Errors and events on this device. No sheet text. Nothing is sent.</p>
        <pre className="app-log-text" tabIndex={0} aria-label="Log lines">
          {text}
        </pre>
        <div aria-live="polite">
          {copied === 'yes' && 'Copied.'}
          {copied === 'failed' && "Couldn't copy. Select the text, or use Download."}
        </div>
      </div>

      <div className="settings-foot">
        <span className="dialog-actions">
          <button type="button" className="dialog-button" onClick={() => void copy()}>
            Copy
          </button>
          <button type="button" className="dialog-button" onClick={downloadAppLog}>
            Download
          </button>
        </span>
        <button type="button" className="primary-button" onClick={onClose}>
          Done
        </button>
      </div>
    </Dialog>
  )
}
