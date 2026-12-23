import { useId } from 'react'
import { DISCLAIMER_CLOSING, DISCLAIMER_CLOSING_LIGHT, disclaimerSections } from '../lib/disclaimer'
import { beaconConfigured } from '../services/usage'
import { Dialog } from './Dialog'
import { CloseIcon } from './icons'

type DisclaimerDialogProps = {
  open: boolean
  onClose: () => void
  returnFocus?: () => HTMLElement | null
}

/**
 * "About using JotCalc": the terms, shown once on first run and from Settings > About. Open while
 * `uiStore.overlay === 'disclaimer'`; "Got it", the close button, Esc and the scrim all close it,
 * and closing it is what records that it was seen.
 */
export function DisclaimerDialog({ open, onClose, returnFocus }: DisclaimerDialogProps) {
  const titleId = useId()
  if (!open) return null
  const sections = disclaimerSections(beaconConfigured())

  return (
    <Dialog label="About using JotCalc" className="whats-new-dialog" onClose={onClose} returnFocus={returnFocus}>
      <div className="whats-new-head">
        <div className="whats-new-title-row">
          <h2 className="settings-title" id={titleId}>
            About using JotCalc
          </h2>
          <button type="button" className="dialog-close" aria-label="Close about using JotCalc" onClick={onClose}>
            <CloseIcon />
          </button>
        </div>
      </div>

      <div className="settings-body disclaimer-body">
        {sections.map((section) => (
          <section key={section.id} className="disclaimer-section" data-section={section.id}>
            <p className="disclaimer-term">
              <strong>{section.heading}</strong> {section.term}
            </p>
            {section.light && <p className="disclaimer-light">{section.light}</p>}
          </section>
        ))}
        <section className="disclaimer-section">
          <p className="disclaimer-term">{DISCLAIMER_CLOSING}</p>
          <p className="disclaimer-light">{DISCLAIMER_CLOSING_LIGHT}</p>
        </section>
      </div>

      <div className="settings-foot">
        <span />
        <button type="button" className="primary-button" onClick={onClose}>
          Got it
        </button>
      </div>
    </Dialog>
  )
}
