import Decimal from 'decimal.js'
import type { LineResult } from '../modules/engine/types'
import { caretPosition } from './sheetText'
import { totalsByUnit } from './summary'
import type { UnitTotal } from './summary'

/**
 * Status-bar figures for a multi-line selection (B2): how many lines are
 * selected and, per unit, the sum of their values.
 */

export type LineRange = { startLine: number; endLine: number }

export type SelectionStats = { lineCount: number; totals: UnitTotal[] }

/**
 * 0-based inclusive line range covered by a selection. A last line that the
 * selection only touches at column 0 (the usual result of shift+down, or of
 * selecting a line together with its newline) is not part of it.
 */
export function selectionLineRange(content: string, selectionStart: number, selectionEnd: number): LineRange {
  const from = Math.min(selectionStart, selectionEnd)
  const to = Math.max(selectionStart, selectionEnd)
  const start = caretPosition(content, from)
  const end = caretPosition(content, to)
  const endLine = end.line > start.line && end.col === 0 ? end.line - 1 : end.line
  return { startLine: start.line, endLine }
}

/** @param startLine, endLine 0-based, inclusive (as returned by `selectionLineRange`) */
export function selectionStats(lines: readonly LineResult[], startLine: number, endLine: number): SelectionStats {
  const first = Math.max(0, Math.min(startLine, endLine))
  const last = Math.min(lines.length - 1, Math.max(startLine, endLine))
  if (last < first) return { lineCount: 0, totals: [] }
  return { lineCount: last - first + 1, totals: totalsByUnit(lines.slice(first, last + 1)) }
}

/**
 * Average of the selected VALUES (sum / number of value lines, not / number
 * of selected lines: headings, notes and blank lines are not values). Null
 * when there is nothing to average or the selection mixes units.
 */
export function selectionAverage(stats: SelectionStats): number | null {
  if (stats.totals.length !== 1) return null
  const [total] = stats.totals
  // In decimal, like the sum
  return total.count === 0 ? null : new Decimal(total.sum).div(total.count).toNumber()
}
