import { useEffect, useId, useRef } from 'react'
import { flushSync } from 'react-dom'
import { useSheetSummary } from '../hooks/useSheetSummary'
import { formatTotal, summaryCaption } from '../lib/summary'
import type { SectionSummary, SheetSummary } from '../lib/summary'
import { useUiStore } from '../state/uiStore'
import { Dialog } from './Dialog'
import { CloseIcon, WarningIcon } from './icons'
import { CopyFigure } from './CopyFigure'
import { copyTextForRow } from '../lib/rowValue'

/**
 * The sheet summary (S1-S3): the total, the sections with their share of it,
 * and the lines that could not be worked out. Sections and issues are buttons
 * that put the caret on their line. A thin renderer over `deriveSummary`
 * (lib/summary.ts), drawn in two places:
 * - SummaryPanel: the desktop panel beside the ledger (Main artboard, right);
 * - SummarySheet: the phone's full-height sheet, opened from the total bar
 *   (M3), in a Dialog.
 *
 * Totals are per unit and never converted (build plan 1.8). Lines that only
 * restate another line are left out of them, and so are unitless numbers in
 * a sheet that has values in a unit (ADR-20260930-004 and its addendum). Each
 * section's share is its part of the sheet total in the sheet's primary unit
 * (the unit with the most values); a section with no value in that unit, or
 * a sheet that sums to zero in it, shows no share. A sheet that mixes units
 * lists a total per unit (at most three).
 */

/**
 * Below this width the panel lies over the ledger's value column instead of
 * beside it (index.css), so it behaves like a popover: Esc and a press
 * anywhere outside it put it away.
 */
const OVERLAY_QUERY = '(max-width: 1099px)'

function panelOverlaysLedger(): boolean {
  return typeof window.matchMedia === 'function' && window.matchMedia(OVERLAY_QUERY).matches
}

/** The editor, for focus to go back to (caret and all) when the panel closes under it. */
const editorElement = () => document.querySelector<HTMLElement>('textarea.ledger-input')

const MAX_TOTALS = 3

type SummaryPanelProps = {
  /** Put the caret on a line (1-based) and focus the editor */
  onGoToLine: (line: number) => void
}

export function SummaryPanel({ onGoToLine }: SummaryPanelProps) {
  const panelRef = useRef<HTMLElement>(null)

  // Overlay widths only: Esc (not one a menu, the filter or the autocomplete
  // already used) or a press outside the panel closes it. The summary toggle
  // is left to its own click, which would otherwise reopen it straight away.
  useEffect(() => {
    const close = () => {
      const panel = panelRef.current
      const hadFocus = panel !== null && panel.contains(document.activeElement)
      useUiStore.getState().setSummaryOpen(false)
      // Focus inside the panel would fall to <body>: hand it to the editor.
      if (hadFocus) editorElement()?.focus({ preventScroll: true })
    }
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.key !== 'Escape' || event.defaultPrevented || event.isComposing) return
      if (!panelOverlaysLedger() || useUiStore.getState().overlay !== null) return
      close()
    }
    const onPointerDown = (event: PointerEvent) => {
      if (!panelOverlaysLedger() || useUiStore.getState().overlay !== null) return
      const target = event.target
      if (!(target instanceof Node) || panelRef.current?.contains(target)) return
      if (target instanceof Element && target.closest('.summary-toggle')) return
      close()
    }
    document.addEventListener('keydown', onKeyDown)
    document.addEventListener('pointerdown', onPointerDown)
    return () => {
      document.removeEventListener('keydown', onKeyDown)
      document.removeEventListener('pointerdown', onPointerDown)
    }
  }, [])

  return (
    <aside className="summary-panel" aria-label="Sheet summary" ref={panelRef}>
      <SummaryContent onGoToLine={onGoToLine} copyHint="Click any value to copy it." />
    </aside>
  )
}

type SummarySheetProps = {
  onClose: () => void
  /** Put the caret on a line (1-based); runs after the sheet has closed */
  onGoToLine: (line: number) => void
  /** Where focus goes when it closes (the editor, caret and all) */
  returnFocus: () => HTMLElement | null
}

/**
 * The phone summary (M3): the same content as the desktop panel, in a
 * full-height sheet. A section or an issue closes it and moves the caret, so
 * the line it names is what the reader sees next.
 */
export function SummarySheet({ onClose, onGoToLine, returnFocus }: SummarySheetProps) {
  const goTo = (line: number) => {
    // Close first: while the sheet is modal, the editor behind it is inert
    // and could not take the caret.
    flushSync(onClose)
    onGoToLine(line)
  }
  return (
    <Dialog label="Sheet summary" className="summary-sheet-dialog" onClose={onClose} returnFocus={returnFocus}>
      <div className="summary-sheet-head">
        <h2 className="summary-sheet-title">Summary</h2>
        <button type="button" className="dialog-close" aria-label="Close summary" onClick={onClose}>
          <CloseIcon />
        </button>
      </div>
      <div className="summary-sheet-body">
        <SummaryContent onGoToLine={goTo} copyHint="Tap any value to copy it." />
      </div>
    </Dialog>
  )
}

type SummaryContentProps = {
  onGoToLine: (line: number) => void
  /** How a value is copied where this is shown: clicked or tapped */
  copyHint: string
}

/** The summary itself: total, sections, issues, then the copy hint. */
export function SummaryContent({ onGoToLine, copyHint }: SummaryContentProps) {
  const { summary } = useSheetSummary()
  const ids = useId()
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language
  if (!summary) return null

  return (
    <>
      <TotalBlock summary={summary} locale={locale} labelId={`${ids}-total`} />
      {summary.sections.length > 0 && (
        <section className="summary-block" aria-labelledby={`${ids}-sections`}>
          <h2 className="summary-label" id={`${ids}-sections`}>
            Sections
          </h2>
          <ul className="summary-list summary-sections">
            {summary.sections.map((section) => (
              <li key={section.line}>
                <SectionRow
                  section={section}
                  showUnit={summary.totals.length > 1}
                  locale={locale}
                  onGoToLine={onGoToLine}
                />
              </li>
            ))}
          </ul>
        </section>
      )}
      {summary.issues.length > 0 && (
        <section className="summary-block" aria-labelledby={`${ids}-issues`}>
          <h2 className="summary-label" id={`${ids}-issues`}>
            Issues <span aria-hidden>·</span> {summary.issues.length}
          </h2>
          <ul className="summary-list summary-issues">
            {summary.issues.map((issue) => (
              <li key={issue.line}>
                <button type="button" className="summary-issue" onClick={() => onGoToLine(issue.line)}>
                  <span className="summary-issue-reason">
                    <WarningIcon size={13} strokeWidth={2} className="summary-issue-icon" />
                    <span>{issue.reason}</span>
                  </span>
                  <span className="summary-issue-detail">
                    Line {issue.line}. {issue.nextStep}
                  </span>
                </button>
              </li>
            ))}
          </ul>
        </section>
      )}
      {summary.valueCount > 0 && <p className="summary-hint">{copyHint}</p>}
    </>
  )
}

type TotalBlockProps = { summary: SheetSummary; locale: string | undefined; labelId: string }

function TotalBlock({ summary, locale, labelId }: TotalBlockProps) {
  const shown = summary.totals.slice(0, MAX_TOTALS)
  const more = summary.totals.length - shown.length
  const mixed = summary.totals.length > 1

  return (
    <section className="summary-block summary-total-block" aria-labelledby={labelId}>
      <h2 className="summary-label" id={labelId}>
        Total
      </h2>
      <div className={mixed ? 'summary-totals mixed' : 'summary-totals'}>
        {shown.length === 0 ? (
          <div className="summary-total">
            <span className="summary-total-number empty">0</span>
          </div>
        ) : (
          shown.map((total) => {
            const { number, unit } = formatTotal(total, locale)
            return (
              <CopyFigure
                className="summary-total"
                key={total.unit ?? ''}
                text={copyTextForRow({ kind: 'section', number, unit })}
              >
                <span className="summary-total-number">{number}</span>
                {unit !== null && <span className="summary-total-unit">{unit}</span>}
              </CopyFigure>
            )
          })
        )}
        {more > 0 && <div className="summary-total-more">+{more} more</div>}
      </div>
      <p className="summary-caption">{summaryCaption(summary)}</p>
    </section>
  )
}

type SectionRowProps = {
  section: SectionSummary
  /** The sheet mixes units, so each section's figure needs its unit */
  showUnit: boolean
  locale: string | undefined
  onGoToLine: (line: number) => void
}

function SectionRow({ section, showUnit, locale, onGoToLine }: SectionRowProps) {
  const single = section.totals.length === 1 ? formatTotal(section.totals[0], locale) : null
  const mixed = section.totals.length > 1
  // A share only means something for a section that has a total of its own.
  const share = single !== null ? section.share : null

  // The name (and share) goes to the section's line; the subtotal beside it
  // copies itself, as a ledger row's value does. Two sibling buttons: a
  // button cannot hold another.
  return (
    <div className="summary-section">
      <button
        type="button"
        className="summary-section-go"
        title={`Go to line ${section.line}`}
        // The visible name and share first (label in name), then the action
        aria-label={`${section.name}${share !== null ? ` ${share}%` : ''}, go to line ${section.line}`}
        onClick={() => onGoToLine(section.line)}
      >
        <span className="summary-section-head">
          <span className="summary-section-name">{section.name}</span>
          {share !== null && <span className="summary-section-share">{share}%</span>}
        </span>
      </button>
      {single !== null && (
        <CopyFigure
          className="summary-section-total"
          text={copyTextForRow({ kind: 'section', number: single.number, unit: single.unit })}
        >
          {single.number}
          {showUnit && single.unit !== null && <span className="summary-section-unit"> {single.unit}</span>}
        </CopyFigure>
      )}
      {mixed && <span className="summary-section-mixed">mixed</span>}
      {share !== null && (
        <span className="summary-bar" aria-hidden>
          <span className="summary-bar-fill" style={{ width: `${Math.min(Math.max(share, 0), 100)}%` }} />
        </span>
      )}
    </div>
  )
}
