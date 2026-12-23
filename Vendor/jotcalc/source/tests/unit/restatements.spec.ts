import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { assignedNames, deriveSummary, formatTotal, isRestatement, summaryCaption } from '../../src/lib/summary'
import { selectionStats } from '../../src/lib/selectionStats'
import { rowValue } from '../../src/lib/rowValue'
import type { LineResult } from '../../src/modules/engine/types'
import { KITCHEN_LINES, LISBON_CONTENT } from './fixtures/sheets'

/**
 * ADR-20260930-004: the Total leaves out lines that only restate another
 * line (a bare reference, or a pure conversion of one). Every expected value
 * below is written out by hand.
 */

const HOTEL = ['nights = 6', 'hotel = nights × €140', 'hotel in USD']

function restatementFlags(source: string[]): boolean[] {
  const lines = evaluateDocument(source).lines
  expect(lines).toHaveLength(source.length)
  const names = assignedNames(lines)
  return lines.map((line: LineResult) => isRestatement(line, names))
}

describe('isRestatement', () => {
  it('a bare reference or a pure conversion of one restates; anything computed does not', () => {
    const source = [
      'rent = 2150', //       literal: counts
      'rent', //              bare name
      'line1', //             bare line reference
      'again = rent', //      named restatement
      'rent to cm', //        conversion of a name
      'line1 in USD', //      conversion of a line
      '(rent) in EUR', //     brackets around the reference
      'rent × 12', //         computes something new
      'line1 + 1', //         computes something new
      'BTC', //               a currency word, not a line of the sheet
      '// rent', //           a note is not a calculation
      '-rent', //             negation is arithmetic
    ]
    expect(restatementFlags(source)).toEqual([
      false, true, true, true, true, true, true, false, false, false, false, false,
    ])
  })
})

describe('deriveSummary leaves out restatements', () => {
  it('the hotel sheet counts only hotel: 840.00 EUR, 1 value', () => {
    const summary = deriveSummary(evaluateDocument(HOTEL).lines, null)
    // `hotel = nights × €140` uses `nights`, so `nights` counts through it
    expect(summary.totals).toEqual([{ unit: 'EUR', sum: 840, count: 1 }])
    expect(summaryCaption(summary)).toBe('1 value.')
  })

  it('without the helper the hotel restatement still counts once: 840.00 EUR, 1 value', () => {
    const summary = deriveSummary(evaluateDocument(['hotel = 6 × €140', 'hotel in USD']).lines, null)
    expect(summary.totals).toEqual([{ unit: 'EUR', sum: 840, count: 1 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '840.00', unit: 'EUR' })
    expect(summaryCaption(summary)).toBe('1 value.')
  })

  it('a sheet in one currency with a restatement and a conversion: Total 300.00 EUR alone', () => {
    const summary = deriveSummary(evaluateDocument(['stay = 3 × €100', 'stay', 'stay in USD']).lines, null)
    expect(summary.totals).toEqual([{ unit: 'EUR', sum: 300, count: 1 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '300.00', unit: 'EUR' })
    expect(summaryCaption(summary)).toBe('1 value.')
  })

  it('line2 + 1 uses line 2, so the Total is 201; line2 alone only restates', () => {
    // Was 401 from 2 values, then 201 under the results-only rule.
    const summary = deriveSummary(evaluateDocument(['# Sum', '200', 'line2 + 1', 'line2']).lines, null)
    expect(summary.totals).toEqual([{ unit: null, sum: 201, count: 1 }])
    // `line2` on its own is a restatement: it neither counts nor uses its original
    const restated = deriveSummary(evaluateDocument(['# Sum', '200', 'line2']).lines, null)
    expect(restated.totals).toEqual([{ unit: null, sum: 200, count: 1 }])
  })

  it('section subtotals and shares leave them out too', () => {
    const source = ['## Rent', 'rent = $1,000', 'rent', '## Food', '$500', 'line5 in USD']
    const summary = deriveSummary(evaluateDocument(source).lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 1500, count: 2 }])
    expect(summary.sections).toHaveLength(2)
    expect(summary.sections).toEqual([
      { line: 1, name: 'Rent', totals: [{ unit: 'USD', sum: 1000, count: 1 }], share: 67 },
      { line: 4, name: 'Food', totals: [{ unit: 'USD', sum: 500, count: 1 }], share: 33 },
    ])
    expect(summaryCaption(summary)).toBe('2 values in 2 sections.')
  })

  it('the selection Sum still adds exactly the selected lines, restatements included', () => {
    const lines = evaluateDocument(['stay = 3 × €100', 'stay']).lines
    expect(selectionStats(lines, 0, 1)).toEqual({ lineCount: 2, totals: [{ unit: 'EUR', sum: 600, count: 2 }] })
  })
})

/**
 * ADR-20260930-004 addendum (Solar-io, 2026-09-30): in a sheet with any value in a
 * unit, unitless numbers (`nights = 6`, `travelers = 2`, a bare `12`) are
 * helper inputs and stay out of every total, count, subtotal and share. A
 * sheet of plain numbers still totals them. Expected values written by hand.
 */
describe('unitless numbers in a sheet with units', () => {
  it('a plain-number sheet still totals them: 2 + 3 and 4 make 9', () => {
    const summary = deriveSummary(evaluateDocument(['2 + 3', '4']).lines, null)
    expect(summary.totals).toEqual([{ unit: null, sum: 9, count: 2 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '9', unit: null })
    expect(summary.valueCount).toBe(2)
    expect(summaryCaption(summary)).toBe('2 values.')
  })

  it('a currency section holding only unitless numbers has no subtotal, no share and no heading figure', () => {
    const source = ['## Cost', 'rent = $1,000', '## Inputs', 'people = 2', '12']
    const lines = evaluateDocument(source).lines
    const summary = deriveSummary(lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 1000, count: 1 }])
    expect(summary.valueCount).toBe(1)
    expect(summary.sections).toEqual([
      { line: 1, name: 'Cost', totals: [{ unit: 'USD', sum: 1000, count: 1 }], share: 100 },
      { line: 3, name: 'Inputs', totals: [], share: null },
    ])
    expect(summaryCaption(summary)).toBe('1 value in 2 sections.')
    // The heading row reads its figure from the section totals.
    expect(rowValue(lines[2], { sectionTotals: summary.sections[1].totals })).toEqual({ kind: 'none' })
  })

  it('a section mixing a currency and a unitless number is not mixed: its subtotal is the currency alone', () => {
    const lines = evaluateDocument(['## Trip', 'travelers = 2', 'flights = 2 × $412']).lines
    const summary = deriveSummary(lines, null)
    expect(summary.sections[0].totals).toEqual([{ unit: 'USD', sum: 824, count: 1 }])
    expect(rowValue(lines[0], { sectionTotals: summary.sections[0].totals })).toEqual({
      kind: 'section',
      number: '824.00',
      unit: 'USD',
    })
    // `flights = travelers × $412` uses travelers, which counts through it
    const building = evaluateDocument(['## Trip', 'travelers = 2', 'flights = travelers × $412']).lines
    expect(deriveSummary(building, null).sections[0].totals).toEqual([{ unit: 'USD', sum: 824, count: 1 }])
  })

  it('the Lisbon trip totals 828.00 EUR and 1,464.00 USD (stay = rate × nights)', () => {
    // Was 966.00 EUR and 1,464.00 USD before the used-line rule
    const summary = deriveSummary(evaluateDocument(LISBON_CONTENT.split('\n')).lines, null)
    expect(summary.totals).toEqual([
      { unit: 'USD', sum: 1464, count: 2 },
      { unit: 'EUR', sum: 828, count: 1 },
    ])
    expect(summary.sections).toEqual([])
    expect(summary.valueCount).toBe(3)
  })

  it('a unitless line added to the Kitchen remodel leaves its one USD total, count and shares alone', () => {
    const withProduct = [...KITCHEN_LINES.slice(0, 3), 'x = 4 × 5', ...KITCHEN_LINES.slice(3)]
    const summary = deriveSummary(evaluateDocument(withProduct).lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 15152, count: 8 }])
    expect(summaryCaption(summary)).toBe('8 values in 3 sections. 1 line skipped.')
    expect(summary.sections.map((section) => section.share)).toEqual([64, 34, 2])
  })

  it('a unit that only a restatement shows does not make a sheet one with units', () => {
    // `rent in EUR` is left out as a restatement, so the sheet's counted values
    // are all plain numbers and it totals them.
    const lines = evaluateDocument(['rent = 2150', 'rent in EUR']).lines
    expect(lines[1].unit).toBe('EUR')
    const summary = deriveSummary(lines, null)
    expect(summary.totals).toEqual([{ unit: null, sum: 2150, count: 1 }])
    expect(summaryCaption(summary)).toBe('1 value.')
  })

  it('the selection Sum still adds the unitless numbers the user selected', () => {
    const lines = evaluateDocument(HOTEL).lines
    expect(selectionStats(lines, 0, 1)).toEqual({
      lineCount: 2,
      totals: [
        { unit: null, sum: 6, count: 1 },
        { unit: 'EUR', sum: 840, count: 1 },
      ],
    })
  })
})
