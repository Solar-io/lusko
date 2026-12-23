import { useMemo } from 'react'
import type { ReactNode } from 'react'
import clsx from 'clsx'
import { useNow } from '../hooks/useNow'
import { formatAgo } from '../lib/relativeTime'
import { saveStatus } from '../lib/saveStatus'
import type { SaveState } from '../lib/saveStatus'
import { selectionAverage, selectionLineRange, selectionStats } from '../lib/selectionStats'
import { caretPosition } from '../lib/sheetText'
import { formatTotal, sheetUsesCoins, sheetUsesRates } from '../lib/summary'
import type { UnitTotal } from '../lib/summary'
import { RatesAttribution } from './RatesAttribution'
import { useDocumentStore } from '../state/documentStore'
import { useRatesStore } from '../state/ratesStore'

/**
 * The status bar (B1-B4; Main, Focus and NewSheet artboards, bottom).
 *
 * Left: where the caret is and how long the sheet is, or, while a selection
 * spans two or more lines, how many lines it covers and the Sum and Average
 * of their values. A selection that mixes units lists a sum per unit and no
 * average (build plan 1.8). Right: how old the exchange rates are, only when
 * the sheet converts currencies, then whether the sheet is saved.
 */

type StatusBarProps = {
  /** From `useAutosave` in App */
  saveState: SaveState
  online: boolean
}

export function StatusBar({ saveState, online }: StatusBarProps) {
  const content = useDocumentStore((state) => state.content)
  const lineCount = useDocumentStore((state) => state.lines.length)
  const results = useDocumentStore((state) => state.results)
  const selectionStart = useDocumentStore((state) => state.selectionStart)
  const selectionEnd = useDocumentStore((state) => state.selectionEnd)
  const ratesUpdatedAt = useRatesStore((state) => state.updatedAt)
  const now = useNow()
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language

  const usesRates = useMemo(() => sheetUsesRates(content), [content])
  const usesCoins = useMemo(() => sheetUsesCoins(content), [content])
  const range = selectionLineRange(content, selectionStart, selectionEnd)
  const multiLine = range.endLine > range.startLine
  const save = saveStatus(saveState, online)

  let left: ReactNode
  if (multiLine) {
    const stats = results ? selectionStats(results.lines, range.startLine, range.endLine) : null
    const average = stats ? selectionAverage(stats) : null
    const selected = range.endLine - range.startLine + 1
    left = (
      <>
        <span className="status-item">{selected} lines selected</span>
        {stats && stats.totals.length > 0 && (
          <span className="status-item">
            Sum{' '}
            {stats.totals.map((total, index) => (
              <span key={total.unit ?? ''}>
                {index > 0 && <span className="status-separator"> · </span>}
                <Figure total={total} locale={locale} />
              </span>
            ))}
          </span>
        )}
        {stats && average !== null && (
          <span className="status-item">
            Average <Figure total={{ ...stats.totals[0], sum: average }} locale={locale} />
          </span>
        )}
      </>
    )
  } else {
    const caret = caretPosition(content, selectionStart)
    left = (
      <>
        <span className="status-item">
          Ln {caret.line + 1}, Col {caret.col + 1}
        </span>
        {content !== '' && (
          <span className="status-item">
            {lineCount} {lineCount === 1 ? 'line' : 'lines'}
          </span>
        )}
      </>
    )
  }

  return (
    <footer className="status-bar" aria-label="Status bar">
      {left}
      <span className="status-spacer" />
      {usesRates && (
        <span className="status-item status-rates">
          {ratesUpdatedAt === null ? 'Rates not updated yet' : `Rates updated ${formatAgo(ratesUpdatedAt, now)}`}
          {usesCoins && (
            <>
              {' · '}
              <RatesAttribution />
            </>
          )}
        </span>
      )}
      <span className={clsx('status-item status-save', `status-save-${save.dot}`)}>
        <span className="status-dot" aria-hidden />
        <span className="status-save-label">{save.label}</span>
      </span>
    </footer>
  )
}

/** A number and its unit, in ink, formatted like the summary total. */
function Figure({ total, locale }: { total: UnitTotal; locale: string | undefined }) {
  const { number, unit } = formatTotal(total, locale)
  return <span className="status-value">{unit === null ? number : `${number} ${unit}`}</span>
}
