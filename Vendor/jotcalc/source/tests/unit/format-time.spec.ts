import { describe, expect, it } from 'vitest'
import { formatTime, formatUnitTotal, timeTotalSeconds, unitLabel } from '../../src/modules/engine/units'

/** The composite time format (design §6.9, Solar-io's Q7 and N4), straight from seconds */
describe('formatTime', () => {
  const rows: Array<[seconds: number, shown: string]> = [
    [5400, '1 h 30 min'],
    [3 * 86_400 + 4 * 3600, '3 days 4 h'],
    [45, '45 s'],
    [2.25 * 3600, '2 h 15 min'],
    [0.5, '0.5 s'],
    [100 / 3, '33.33 s'],
    [60 / 7, '8.57 s'],
    [600 / 7, '1 min 26 s'],
    // exact to 4 decimals, so shown exactly (ADR-009 addendum)
    [59.999, '59.999 s'],
    [59.99999, '1 min'],
    [0.36, '0.36 s'],
    [7 * 86_400, '7 days'],
    [400 * 86_400, '400 days'],
    [86_401, '1 day 1 s'],
    [-5400, '-1 h 30 min'],
    [-90, '-1 min 30 s'],
    [40_000, '11 h 6 min 40 s'],
    [1000 * 86_400, '1,000 days'],
    [0, '0 s'],
    // N4: three parts at most, the last rounded half-up, zero parts dropped
    [8_000_000, '92 days 14 h 13 min'],
    [5380, '1 h 29 min 40 s'],
    [2 * 86_400 + 3 * 3600 + 59 * 60 + 50, '2 days 4 h'],
    [3599.6, '1 h'],
    [-8_000_000, '-92 days 14 h 13 min'],
    [86_400 + 2 * 3600 + 5 * 60 + 30, '1 day 2 h 6 min'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(25)
  })
  it.each(rows)('%d s shows %s', (seconds, shown) => {
    expect(formatTime(seconds)).toBe(shown)
  })

  it('the seconds a composite stands for (a time row magnitude) are not capped', () => {
    expect(timeTotalSeconds(8_000_000.4)).toBe(8_000_000)
    expect(timeTotalSeconds(3599.6)).toBe(3600)
    expect(timeTotalSeconds(100 / 3)).toBe(33.33)
    expect(timeTotalSeconds(-90.5)).toBe(-91)
  })
})

describe('formatUnitTotal and unitLabel', () => {
  it('time totals are composites; other keys take their label', () => {
    expect(formatUnitTotal('time', 5445)).toEqual({ number: '1 h 30 min 45 s', unit: null })
    expect(formatUnitTotal('month', 4)).toEqual({ number: '4', unit: 'months' })
    expect(formatUnitTotal('month', 1)).toEqual({ number: '1', unit: 'month' })
    expect(formatUnitTotal('degF', 101)).toEqual({ number: '101', unit: '°F' })
    expect(formatUnitTotal('km/min', 2)).toEqual({ number: '2', unit: 'km/min' })
  })

  it('word units take a plural, symbols never do', () => {
    expect(unitLabel('day', 3)).toBe('days')
    expect(unitLabel('day', 1)).toBe('day')
    expect(unitLabel('day', -1)).toBe('day')
    expect(unitLabel('acre', 2)).toBe('acres')
    expect(unitLabel('km', 3)).toBe('km')
    expect(unitLabel('h', 3)).toBe('h')
  })
})
