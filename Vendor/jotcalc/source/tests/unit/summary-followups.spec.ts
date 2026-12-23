import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { deriveSummary, formatTotal } from '../../src/lib/summary'

/**
 * QA round 3 follow-ups on the engine and the summary. Expected figures are
 * written out, never derived from the code under test.
 */

/** The summary TOTAL a sheet shows, as text: `11.00 USD` */
function totalShown(lines: string[]): string {
  const summary = deriveSummary(evaluateDocument(lines).lines, null)
  return summary.totals
    .map((total) => {
      const { number, unit } = formatTotal(total, 'en-US')
      return [number, unit].filter(Boolean).join(' ')
    })
    .join(' + ')
}

describe('line.X is not a reference (ADR-20260930-026)', () => {
  it('$5 / $6 / line.line1 + $1: line 3 is an error and the TOTAL is 11.00, never 17.00', () => {
    const lines = evaluateDocument(['$5', '$6', 'line.line1 + $1']).lines
    expect(lines[2].error).toBe('undefined variable: line')
    expect(totalShown(['$5', '$6', 'line.line1 + $1'])).toBe('11.00 USD')
  })

  it('a variable named line is the variable: line = 5 / line + 1 is 6', () => {
    const lines = evaluateDocument(['line = 5', 'line + 1']).lines
    expect(lines[1].error).toBeUndefined()
    expect(lines[1].display).toBe('6')
  })

  it('line1 + $1 uses line 1, so that sheet totals 6.00 + 6.00 = 12.00 USD', () => {
    expect(totalShown(['$5', '$6', 'line1 + $1'])).toBe('12.00 USD')
  })
})

describe('an ISO-shaped date that is not a day is refused (ADR-20260930-015 addendum)', () => {
  it('2026-13-5 is Invalid date, not 2,008', () => {
    expect(evaluateDocument(['2026-13-5']).lines[0].error).toBe('Invalid date: 2026-13-5')
  })

  it('2026-1-32 and 1500-20-10 are Invalid date too', () => {
    expect(evaluateDocument(['2026-1-32']).lines[0].error).toBe('Invalid date: 2026-1-32')
    expect(evaluateDocument(['1500-20-10']).lines[0].error).toBe('Invalid date: 1500-20-10')
  })

  it('2026-1-5 is still a date and 2026 - 12 - 25 with spaces still subtracts', () => {
    expect(evaluateDocument(['2026-1-5']).lines[0].display).toBe('Jan 5 2026')
    expect(evaluateDocument(['2026 - 12 - 25']).lines[0].value).toBe(1989)
  })
})

describe('a fiat TOTAL never contradicts its rows (ADR-20260930-017 addendum)', () => {
  it('three 1 JPY to USD rows show 0.0064 each and total 0.0192, not 0.02', () => {
    const rows = evaluateDocument(['1 JPY to USD', '1 JPY to USD', '1 JPY to USD']).lines
    expect(rows.map((row) => row.display)).toEqual(['0.0064', '0.0064', '0.0064'])
    expect(totalShown(['1 JPY to USD', '1 JPY to USD', '1 JPY to USD'])).toBe('0.0192 USD')
  })

  it('three $10 / 3 rows and one 1 JPY to USD total 9.9964, not 10.00', () => {
    expect(totalShown(['$10 / 3', '$10 / 3', '$10 / 3', '1 JPY to USD'])).toBe('9.9964 USD')
  })

  it('rows in whole cents keep a cents TOTAL: 9.99 and 5.00', () => {
    expect(totalShown(['$10 / 3', '$10 / 3', '$10 / 3'])).toBe('9.99 USD')
    expect(totalShown(['$5'])).toBe('5.00 USD')
    expect(totalShown(['$1,000.5', '$2'])).toBe('1,002.50 USD')
  })
})
