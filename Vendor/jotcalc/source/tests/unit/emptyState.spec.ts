import { afterEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { insertText } from '../../src/lib/editPipeline'
import { EXAMPLES, exampleRows } from '../../src/lib/examples'

/**
 * The empty sheet's example list (N2). Every example must work when it is
 * dropped into an empty sheet, and the result printed next to it must be what
 * the sheet will then show.
 */

afterEach(() => {
  vi.useRealTimers()
})

describe('empty sheet examples', () => {
  it('every example evaluates without an error', () => {
    expect(EXAMPLES).toHaveLength(6)
    for (const example of EXAMPLES) {
      // Exactly what a click does: insert the typed text into an empty sheet.
      const { content } = insertText('', 0, 0, example.insert ?? example.line)
      const results = evaluateDocument(content.split('\n'), 'en-US').lines
      expect(results.length, example.line).toBeGreaterThan(0)
      for (const line of results) expect(line.error, `${example.line}: ${line.raw}`).toBeUndefined()
    }
    // And together, the way the labels are computed.
    const together = evaluateDocument(exampleRows('en-US').map((row) => row.display), 'en-US').lines
    expect(together).toHaveLength(6)
    for (const line of together) expect(line.error, line.raw).toBeUndefined()
  })

  it('shows each line as the sheet will hold it, with the result the sheet will show', () => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(2026, 8, 30, 12))
    const rows = exampleRows('en-US')
    expect(rows).toHaveLength(6)
    expect(rows.map((row) => row.display)).toEqual([
      '48 in to cm',
      'today + 200d',
      'days until 12/25/2026',
      'rent = $2,150',
      'rent × 12',
      '## Housing',
    ])
    // `rent × 12` keeps the currency `rent` carries (ADR-20260930-001), so
    // the label matches both the sheet and the artboard.
    expect(rows.map((row) => row.label)).toEqual([
      '121.92 cm',
      'Apr 18 2027',
      '86 days',
      '2,150.00 USD',
      '25,800.00 USD',
      'starts a section with its own subtotal',
    ])
    expect(rows.map((row) => row.isNote)).toEqual([false, false, false, false, false, true])
    // `rent × 12` brings the line it depends on.
    expect(rows[4].insert).toBe('rent = $2150\nrent*12')
  })
})
