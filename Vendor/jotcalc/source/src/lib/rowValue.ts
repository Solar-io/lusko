import type { LineResult } from '../modules/engine/types'
import { describeError } from './errorWording'
import { formatTotal, isSectionHeading } from './summary'
import type { UnitTotal } from './summary'

/**
 * What one ledger row shows in the value column, decided in one place so the
 * cell that paints it and the text a click copies can never disagree.
 */
export type RowValue =
  /** Nothing to show: blank lines, notes, labels, the `#` title, an empty section */
  | { kind: 'none' }
  /** The line is still being typed (see `isPendingLine`): a muted `…` */
  | { kind: 'pending' }
  | { kind: 'error'; reason: string; nextStep: string; token: string | null }
  | { kind: 'value'; number: string; unit: string | null }
  /** A `##` heading whose section adds up in a single unit */
  | { kind: 'section'; number: string; unit: string | null }
  /** A `##` heading whose section mixes units, so there is no one total */
  | { kind: 'section-mixed' }

export type RowContext = {
  /** True when this is the caret line and it still looks unfinished */
  pending?: boolean
  /**
   * For a `##` heading: that section's per-unit totals from `deriveSummary`.
   * The engine's own `subtotal` adds raw base-unit values and is never shown.
   */
  sectionTotals?: readonly UnitTotal[]
  locale?: string
  /** Every line of the sheet: words a `lineN` that points at a failed line (errorWording) */
  sheet?: readonly LineResult[]
}

const NONE: RowValue = { kind: 'none' }

export function rowValue(result: LineResult | undefined, context: RowContext = {}): RowValue {
  if (!result) return NONE
  if (result.error) {
    if (context.pending) return { kind: 'pending' }
    return { kind: 'error', ...describeError(result.error, result.raw, context.sheet) }
  }
  if (result.type === 'heading') {
    if (!isSectionHeading(result)) return NONE
    const totals = context.sectionTotals ?? []
    if (totals.length === 0) return NONE
    if (totals.length > 1) return { kind: 'section-mixed' }
    return { kind: 'section', ...formatTotal(totals[0], context.locale) }
  }
  if (result.type !== 'calc' || result.display == null) return NONE
  return { kind: 'value', number: result.display, unit: result.unit ?? null }
}

/** The exact string a click on the value cell copies; `''` means nothing to copy. */
export function copyTextForRow(value: RowValue): string {
  switch (value.kind) {
    case 'value':
    case 'section':
      // A percent copies as it is written: `20%`, not `20 %`
      if (value.unit === '%') return `${value.number}%`
      return value.unit ? `${value.number} ${value.unit}` : value.number
    case 'error':
      return value.reason
    default:
      return ''
  }
}

export function copyTextForResult(result: LineResult | undefined, context: RowContext = {}): string {
  return copyTextForRow(rowValue(result, context))
}
