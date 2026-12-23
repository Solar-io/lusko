import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { describeError } from '../../src/lib/errorWording'

// Frozen "today" = 2026-09-06 local. Every expectation below is derived from
// this mock and hardcoded (verified against luxon at authoring time), so the
// tests can never self-adjust to a moving clock.
const MOCK_NOW = new Date('2026-09-06T12:00:00')

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(MOCK_NOW)
})

afterEach(() => {
  vi.useRealTimers()
})

describe('natural date pre-pass', () => {
  describe('today/now spans', () => {
    it('today + 200d is a date rendering Mar 25 2027', () => {
      const result = evaluateDocument(['today + 200d'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Mar 25 2027')
      expect(result.lines[0].value).toBeCloseTo(Date.parse('2027-03-25T00:00:00'), -3)
    })

    it('today - 2w is a date rendering Aug 23 2026', () => {
      const result = evaluateDocument(['today - 2w'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Aug 23 2026')
    })

    it('today + 6m is six calendar months (Mar 6 2027, not 180 days)', () => {
      const result = evaluateDocument(['today + 6m'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Mar 6 2027')
    })

    it('today + 1y is one calendar year (Sep 6 2027)', () => {
      const result = evaluateDocument(['today + 1y'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Sep 6 2027')
    })

    it('now + 2d is a date rendering Sep 8 2026', () => {
      const result = evaluateDocument(['now + 2d'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Sep 8 2026')
    })

    it('span lines are excluded from the running total', () => {
      const result = evaluateDocument(['100', 'today + 200d'])
      expect(result.runningTotal).toBe(100)
    })

    it('bare today becomes today()', () => {
      const result = evaluateDocument(['today'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Sep 6 2026')
      expect(result.lines[0].value).toBeCloseTo(Date.parse('2026-09-06T00:00:00'), -3)
    })

    it('bare now becomes now()', () => {
      const result = evaluateDocument(['now'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].value).toBe(MOCK_NOW.getTime())
    })

    it('an explicit today() call is not rewritten twice', () => {
      const result = evaluateDocument(['today()'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Sep 6 2026')
    })
  })

  describe('days until / days since', () => {
    it('days until 12/1/2026 is a duration of 86 days', () => {
      const result = evaluateDocument(['days until 12/1/2026'])
      expect(result.lines[0].kind).toBe('duration')
      expect(Math.round(result.lines[0].value ?? Number.NaN)).toBe(86)
      expect(result.lines[0].display).toBe('86')
      expect(result.lines[0].unit).toBe('days')
    })

    it('days until accepts ISO date literals', () => {
      const result = evaluateDocument(['days until 2026-12-01'])
      expect(Math.round(result.lines[0].value ?? Number.NaN)).toBe(86)
    })

    it('days since 3/1/2026 is positive 189', () => {
      const result = evaluateDocument(['days since 3/1/2026'])
      expect(Math.round(result.lines[0].value ?? Number.NaN)).toBe(189)
    })

    it('days since a future date is negative', () => {
      const result = evaluateDocument(['days since 12/1/2026'])
      expect(Math.round(result.lines[0].value ?? Number.NaN)).toBe(-86)
    })

    it('days until keeps its duration kind through an assignment', () => {
      const result = evaluateDocument(['trip = days until 12/1/2026'])
      expect(result.lines[0].kind).toBe('duration')
      expect(result.lines[0].unit).toBe('days')
    })
  })

  describe('US M/D/YYYY literals', () => {
    it('bare 12/1/2026 is a date rendering Dec 1 2026', () => {
      const result = evaluateDocument(['12/1/2026'])
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Dec 1 2026')
      expect(result.lines[0].value).toBeCloseTo(Date.parse('2026-12-01T00:00:00'), -3)
    })

    it('subtracting one date literal from another is a date-arithmetic error, not milliseconds', () => {
      // Deliberate change (ADR-20260930-002): this used to give 86,400,000.
      const result = evaluateDocument(['12/25/2026 - 12/24/2026'])
      expect(result.lines[0].error).toMatch(/date arithmetic/i)
      expect(result.lines[0].value).toBeUndefined()
    })

    it('an impossible M/D/YYYY date is an error, not division (ADR-20260930-015)', () => {
      // It used to be left as chained division: 13 / 45 / 2026 = 0.000143
      const [line] = evaluateDocument(['13/45/2026']).lines
      expect(line.value).toBeUndefined()
      expect(line.error).toBe('Invalid date: 13/45/2026')
    })
  })

  describe('arithmetic on a date variable or literal', () => {
    const at = (lines: string[], index: number) => evaluateDocument(lines).lines[index]

    it('the Main artboard: start = Oct 12 2026, start + 6 weeks is Nov 23 2026', () => {
      const result = evaluateDocument(['start = Oct 12 2026', 'start + 6 weeks'])
      expect(result.lines).toHaveLength(2)
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[0].display).toBe('Oct 12 2026')
      expect(result.lines[1].error).toBeUndefined()
      expect(result.lines[1].kind).toBe('date')
      expect(result.lines[1].display).toBe('Nov 23 2026')
    })

    it('every spelling of a span after a date variable gives the same date', () => {
      const spellings = ['start + 6w', 'start + 6 weeks', 'start + 6 week', 'start + 42d', 'start + 42 days', 'start+6W']
      expect(spellings).toHaveLength(6)
      for (const line of spellings) {
        const result = at(['start = 10/12/2026', line], 1)
        expect(result.error).toBeUndefined()
        expect(result.kind).toBe('date')
        expect(result.display).toBe('Nov 23 2026')
      }
    })

    it('minus, months, years, chains and lineN', () => {
      expect(at(['start = Oct 12 2026', 'start - 1 week'], 1).display).toBe('Oct 5 2026')
      // Months are calendar steps (ADR-20260930-007): 30 days would be Nov 11.
      expect(at(['start = Oct 12 2026', 'start + 1 month'], 1).display).toBe('Nov 12 2026')
      expect(at(['start = Oct 12 2026', 'start + 1y'], 1).display).toBe('Oct 12 2027')
      expect(at(['start = Oct 12 2026', 'start + 6 weeks + 2 days'], 1).display).toBe('Nov 25 2026')
      expect(at(['Oct 12 2026', 'line1 + 1w'], 1).display).toBe('Oct 19 2026')
      expect(at(['start = Oct 12 2026', 'end = start + 6 weeks', 'end + 1d'], 2).display).toBe('Nov 24 2026')
    })

    it('months and years are calendar steps, clamped to the end of a short month', () => {
      // Each expectation differs from the old 30-day month / 365-day year.
      const cases: Array<[string[], string]> = [
        [['Jan 31 2026 + 1 month'], 'Feb 28 2026'],
        [['Mar 31 2026 - 1 month'], 'Feb 28 2026'],
        [['Jan 15 2026 + 12 months'], 'Jan 15 2027'],
        [['Jan 1 2028 + 1 year'], 'Jan 1 2029'],
        [['Feb 29 2028 + 1y'], 'Feb 28 2029'],
        [['start = Jan 31 2026', 'start + 1 month + 1 day'], 'Mar 1 2026'],
        [['Jan 31 2026 + 1m', 'line1 + 1m'], 'Mar 28 2026'],
      ]
      expect(cases).toHaveLength(7)
      for (const [lines, shown] of cases) {
        const result = at(lines, lines.length - 1)
        expect(result.error).toBeUndefined()
        expect(result.kind).toBe('date')
        expect(result.display).toBe(shown)
      }
    })

    it('a date moved by months or years is still a date, not a number to multiply', () => {
      expect(at(['start = Oct 12 2026', '(start + 1 month) × 2'], 1).error).toBeDefined()
      expect(at(['start = Oct 12 2026', '(start + 1 year) × 2'], 1).error).toBeDefined()
    })

    it('today + 6 weeks and a date literal plus a span', () => {
      expect(at(['today + 6 weeks'], 0).display).toBe('Oct 18 2026')
      expect(at(['Oct 12 2026 + 1 week'], 0).display).toBe('Oct 19 2026')
    })

    it('a date variable on its own is a date, not a number', () => {
      const result = at(['start = Oct 12 2026', 'kickoff = start'], 1)
      expect(result.kind).toBe('date')
      expect(result.display).toBe('Oct 12 2026')
    })

    it('month-name date literals parse', () => {
      const literals = ['Oct 12 2026', 'October 12, 2026', '12 Oct 2026', 'Oct 12th, 2026', 'oct 12 2026']
      expect(literals).toHaveLength(5)
      for (const literal of literals) {
        const result = at([`d2 = ${literal}`], 0)
        expect(result.error).toBeUndefined()
        expect(result.kind).toBe('date')
        expect(result.display).toBe('Oct 12 2026')
      }
      expect(at(['Feb 30 2026'], 0).kind).not.toBe('date')
      expect(at(['days until Oct 12 2026'], 0).display).toBe('36')
    })

    it('a date plus a bare number is an error in plain words, with no value and no share of the total', () => {
      const bad = ['start + 6', 'start × 2', 'start + start', '6 + start', 'today + 5', 'round(start)']
      expect(bad).toHaveLength(6)
      for (const line of bad) {
        const result = evaluateDocument(['100', 'start = 10/12/2026', line])
        expect(result.lines[2].error).toMatch(/date arithmetic/i)
        expect(result.lines[2].value).toBeUndefined()
        expect(result.lines[2].display).toBeUndefined()
        expect(result.runningTotal).toBe(100)
      }
      expect(describeError(at(['start = Oct 12 2026', 'start + 6'], 1).error ?? '', 'start + 6').reason).toBe(
        'Add days, weeks, months or years to a date',
      )
    })

    it('hours are not a date span: now + 2h is an error, addHours(now, 2) still works', () => {
      expect(at(['now + 2h'], 0).error).toMatch(/date arithmetic/i)
      const later = at(['addHours(now, 2)'], 0)
      expect(later.error).toBeUndefined()
      expect(later.kind).toBe('date')
      expect(later.value).toBe(Date.parse('2026-09-06T14:00:00'))
    })

    it('dates as function arguments still work', () => {
      // diffDays is a day quantity (QA round 4): hours come from `to h`
      const result = evaluateDocument(['a = Oct 12 2026', 'b = a + 6 weeks', 'diffDays(a, b)', 'diffDays(a, b) to h', 'addDays(a, 1)'])
      expect(result.lines[2].display).toBe('42')
      expect(result.lines[2].unit).toBe('days')
      expect(result.lines[3].value).toBe(1008)
      expect(result.lines[3].unit).toBe('h')
      expect(result.lines[4].display).toBe('Oct 13 2026')
    })
  })

  describe('non-dates are unaffected', () => {
    it('200d alone is 200 days, not a date (d is the day symbol, ADR-20260930-019)', () => {
      const result = evaluateDocument(['200d'])
      expect(result.lines[0].error).toBeUndefined()
      // the pre-pass did not turn it into a date
      expect(result.lines[0].kind).toBe('number')
      expect(result.lines[0].display).toBe('200')
      expect(result.lines[0].unit).toBe('days')
    })

    it('todayx is not rewritten as today', () => {
      const result = evaluateDocument(['todayx'])
      expect(result.lines[0].error).toContain('todayx')
    })
  })
})
