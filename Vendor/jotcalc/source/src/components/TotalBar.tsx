import { useSheetSummary } from '../hooks/useSheetSummary'
import { formatTotal } from '../lib/summary'
import { ChevronUpIcon } from './icons'

type TotalBarProps = {
  /** Open the summary sheet */
  onOpen: () => void
}

/**
 * The phone total bar (M3; MobileEditor artboard, under the rows): the sheet's
 * total in its unit, and the way into the summary. Totals are never converted
 * (build plan 1.8), so a sheet whose values are in more than one unit reads
 * `Mixed units` here and lists a total per unit in the summary.
 */
export function TotalBar({ onOpen }: TotalBarProps) {
  const { summary } = useSheetSummary()
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language
  const totals = summary?.totals ?? []

  let figure
  /** What the figure says, for the button's name (the visible spans leave gaps a screen reader reads) */
  let spoken: string
  if (totals.length > 1) {
    figure = <span className="total-bar-mixed">Mixed units</span>
    spoken = 'Mixed units'
  } else if (totals.length === 1) {
    const { number, unit } = formatTotal(totals[0], locale)
    spoken = unit === null ? number : `${number} ${unit}`
    figure = (
      <span className="total-bar-figure">
        {number}
        {unit !== null && <span className="total-bar-unit"> {unit}</span>}
      </span>
    )
  } else {
    figure = <span className="total-bar-figure empty">0</span>
    spoken = '0'
  }

  return (
    <button
      type="button"
      className="total-bar"
      aria-haspopup="dialog"
      aria-label={`Total ${spoken}, open the summary`}
      onClick={onOpen}
    >
      <span className="total-bar-label">Total</span>
      {figure}
      <ChevronUpIcon className="total-bar-chevron" />
    </button>
  )
}
