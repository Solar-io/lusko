import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { selectionAverage, selectionLineRange, selectionStats } from '../../src/lib/selectionStats'
import { KITCHEN_LINES } from './fixtures/sheets'

/**
 * The Main artboard's status bar: "2 lines selected · Sum 8,246.00 USD ·
 * Average 4,123.00 USD" for the cabinets (5,390) and countertop (2,856) lines.
 */

const lines = evaluateDocument(KITCHEN_LINES).lines
const content = KITCHEN_LINES.join('\n')
/** Offset of column 0 of a 0-based line */
const lineStart = (index: number) => KITCHEN_LINES.slice(0, index).join('\n').length + (index > 0 ? 1 : 0)

describe('selectionStats', () => {
  it('two selected lines: sum 8246, average 4123 USD', () => {
    expect(lines).toHaveLength(19)

    const stats = selectionStats(lines, 5, 6)
    expect(stats.lineCount).toBe(2)
    expect(stats.totals).toEqual([{ unit: 'USD', sum: 8246, count: 2 }])
    expect(selectionAverage(stats)).toBe(4123)

    // Taking the `## Materials` heading in as well adds a line but no value:
    // the average is over the two values, not the three lines.
    const withHeading = selectionStats(lines, 4, 6)
    expect(withHeading.lineCount).toBe(3)
    expect(withHeading.totals).toEqual([{ unit: 'USD', sum: 8246, count: 2 }])
    expect(selectionAverage(withHeading)).toBe(4123)
  })

  it('a last line touched only at column 0 is excluded', () => {
    // From the start of line 6 (cabinets) to column 0 of line 8 (tile).
    const range = selectionLineRange(content, lineStart(5), lineStart(7))
    expect(range).toEqual({ startLine: 5, endLine: 6 })
    expect(selectionStats(lines, range.startLine, range.endLine).totals).toEqual([
      { unit: 'USD', sum: 8246, count: 2 },
    ])

    // One character into line 8 and it counts.
    expect(selectionLineRange(content, lineStart(5), lineStart(7) + 1)).toEqual({ startLine: 5, endLine: 7 })
    // Direction does not matter (a selection dragged upwards).
    expect(selectionLineRange(content, lineStart(7), lineStart(5))).toEqual({ startLine: 5, endLine: 6 })
    // A collapsed caret at column 0 is its own line, not the one above.
    expect(selectionLineRange(content, lineStart(7), lineStart(7))).toEqual({ startLine: 7, endLine: 7 })
  })

  it('mixed units have no average; an empty selection has no totals', () => {
    const mixed = selectionStats(evaluateDocument(['48 in', '$20']).lines, 0, 1)
    expect(mixed.totals).toHaveLength(2)
    expect(selectionAverage(mixed)).toBeNull()

    const blank = selectionStats(lines, 3, 3)
    expect(blank).toEqual({ lineCount: 1, totals: [] })
    expect(selectionAverage(blank)).toBeNull()
  })
})
