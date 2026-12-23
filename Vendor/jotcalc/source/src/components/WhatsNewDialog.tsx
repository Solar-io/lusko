import { useId } from 'react'
import { APP_VERSION, RELEASES } from '../lib/appRelease'
import { whatsNewLead } from '../lib/whatsNew'
import type { Release } from '../lib/whatsNew'
import { Dialog } from './Dialog'
import { ReleaseNotes } from './ReleaseNotes'
import { CloseIcon } from './icons'

type WhatsNewDialogProps = {
  open: boolean
  /** The releases since the last visit, newest first (hooks/useWhatsNewOnLaunch) */
  releases: readonly Release[]
  onClose: () => void
  /** Settings > What's new, for the full history */
  onShowAll: () => void
  returnFocus?: () => HTMLElement | null
}

/**
 * The popup on the first launch of a new build: every release since the
 * version this browser last opened, features and fixes apart. Open while
 * `uiStore.overlay === 'whats-new'`; Got it, the close button, Esc and the
 * scrim close it. It shows once: the launch has already recorded the version.
 */
export function WhatsNewDialog({ open, releases, onClose, onShowAll, returnFocus }: WhatsNewDialogProps) {
  const titleId = useId()
  if (!open || releases.length === 0) return null
  // Older releases exist that this popup does not show: offer the full list.
  const hasEarlier = RELEASES.length > releases.length

  return (
    <Dialog label="What's new" className="whats-new-dialog" onClose={onClose} returnFocus={returnFocus}>
      <div className="whats-new-head">
        <div className="whats-new-title-row">
          <h2 className="settings-title" id={titleId}>
            What's new in JotCalc
          </h2>
          <button type="button" className="dialog-close" aria-label="Close what's new" onClick={onClose}>
            <CloseIcon />
          </button>
        </div>
        <p className="whats-new-lead">{whatsNewLead(APP_VERSION, releases.length)}</p>
      </div>

      <div className="settings-body whats-new-body">
        <ReleaseNotes releases={releases} currentVersion={APP_VERSION} />
      </div>

      <div className="settings-foot">
        {hasEarlier ? (
          <button type="button" className="shortcuts-toggle" onClick={onShowAll}>
            <span>Earlier releases</span>
          </button>
        ) : (
          <span />
        )}
        <button type="button" className="primary-button" onClick={onClose}>
          Got it
        </button>
      </div>
    </Dialog>
  )
}
