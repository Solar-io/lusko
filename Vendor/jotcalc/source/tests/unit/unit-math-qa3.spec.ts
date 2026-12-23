import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument, formatNumber } from '../../src/modules/engine/evaluate'
import type { LineResult } from '../../src/modules/engine/types'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { deriveSummary, formatTotal } from '../../src/lib/summary'
import { describeError } from '../../src/lib/errorWording'
import { insertText } from '../../src/lib/editPipeline'

/**
 * Unit-math QA round 3 (2026-10-01). Every expectation is a literal; today is
 * fixed at Sep 30 2026, noon. A row reads `display unit` or `!error`; sheets
 * separate lines with `\n`. Typed rows go key by key through `insertText`.
 */

const saved = { ...currencyRates }
beforeEach(() => {
  Object.assign(currencyRates, { USD: 1, EUR: 0.92, GBP: 0.79, JPY: 157, BTC: 90_000 })
  vi.useFakeTimers({ toFake: ['Date'] })
  vi.setSystemTime(new Date(2026, 8, 30, 12))
})
afterEach(() => {
  Object.assign(currencyRates, saved)
  vi.useRealTimers()
})

function lastLine(text: string): LineResult {
  const lines = evaluateDocument(text.split('\n')).lines
  return lines[lines.length - 1]
}
function shown(line: LineResult): string {
  if (line.error) return `!${line.error}`
  return [line.display, line.unit].filter((part) => part !== undefined && part !== '').join(' ')
}
const outcome = (text: string) => shown(lastLine(text))
const rows = (text: string) => evaluateDocument(text.split('\n')).lines.map(shown)

function typed(keys: string): string {
  let state = { content: '', caret: 0 }
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state.content.trimEnd()
}

function totals(text: string): string[] {
  const summary = deriveSummary(evaluateDocument(text.split('\n')).lines, null)
  return summary.totals.map((total) => Object.values(formatTotal(total)).filter(Boolean).join(' '))
}

describe('1. a total of converted times adds the exact durations (ADR-023 addendum)', () => {
  const cases: Array<[sheet: string, rowsShown: string[], total: string]> = [
    ['100 min to h', ['1.67 h'], '1 h 40 min'],
    ['50 min to h', ['0.833 h'], '50 min'],
    ['1 h to weeks', ['0.00595 weeks'], '1 h'],
    ['7 h to days', ['0.292 days'], '7 h'],
    ['100 days to weeks', ['14.29 weeks'], '100 days'],
    ['30 min\n100 min to h', ['30 min', '1.67 h'], '2 h 10 min'],
    ['90.5 s to min\n90.5 s to min', ['1.51 min', '1.51 min'], '3 min 1 s'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(7)
  })
  it.each(cases)('%s', (sheet, rowsShown, total) => {
    expect(rows(sheet)).toEqual(rowsShown)
    expect(totals(sheet)).toEqual([total])
  })
  it('magnitude is the exact seconds', () => {
    expect(lastLine('100 min to h').magnitude).toBe(6000)
    expect(lastLine('50 min to h').magnitude).toBe(3000)
  })
})

describe('2. days until / since is a day quantity (ADR-018 addendum)', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['days until 12/25/2026', '86 days'],
    ['days until 12/25/2026 + 1 day', '87 days'],
    ['days until 12/25/2026 - 1 day', '85 days'],
    ['days until 12/25/2026\nline1 - 1 day', '85 days'],
    ['x = days until 12/25/2026\nx + 1 week', '93 days'],
    ['x = days until 12/25/2026\nx to weeks', '12.29 weeks'],
    ['days until 12/25/2026 to h', '2,064 h'],
    ['days since 1/1/2026', '272 days'],
    ['days since 1/1/2026 + 1 week', '279 days'],
    ['days until 12/25/2026 + 5', '!Time needs a unit: 5 (days)'],
    // diffDays is a day quantity too; × 24 was 2,064 days (QA round 4), now refused (§7, Solar-io 2026-10-01)
    ['diffDays(today(), 12/25/2026) * 24', '!Days times 24: 86 days × 24'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(11)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed key by key', () => {
    const text = typed('days until 12/25/2026 + 1 day ')
    expect(text).toBe('days until 12/25/2026 + 1 day')
    expect(outcome(text)).toBe('87 days')
  })
  it('the line is still a duration', () => {
    expect(lastLine('days until 12/25/2026').kind).toBe('duration')
    expect(lastLine('days since 1/1/2026').kind).toBe('duration')
  })
  it('totals with other times', () => {
    expect(totals('days until 12/25/2026\n1 day')).toEqual(['87 days'])
  })
  it('a plain number beside it is worded honestly', () => {
    expect(describeError('Time needs a unit: 5 (days)', 'days until 12/25/2026 + 5')).toEqual({
      reason: "5 has no unit, and a time won't guess one",
      nextStep: 'Give 5 a unit, as in 5 days.',
      token: null,
    })
  })
})

describe('3a. no digits a double cannot hold', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['12345678901234567890', '!Too many digits to calculate exactly: 12345678901234567890'],
    ['9007199254740993', '!Too many digits to calculate exactly: 9007199254740993'],
    ['0.1234567890123456', '!Too many digits to calculate exactly: 0.1234567890123456'],
    ['123456789012345', '123,456,789,012,345'],
    ['1000000000000000000000', '1,000,000,000,000,000,000,000'],
    // QA round 4: exact needs 17 digits, so scientific with 15 (was 1,000,000,000,000,000)
    ['1e15 + 0.3', '1.00000000000000e15'],
    ['0.000000000000000000001 * 5', '5e-21'],
    ['"9007199254740993" + 0', '!parse error: not a calculation'],
    ['"abc"', '!parse error: not a calculation'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(9)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed: the grouped literal is refused too', () => {
    const text = typed('12345678901234567890 ')
    expect(text).toBe('12,345,678,901,234,567,890')
    expect(outcome(text)).toBe('!Too many digits to calculate exactly: 12345678901234567890')
  })
  it('1e300 in e-notation is fine', () => {
    expect(lastLine('1e300').value).toBe(1e300)
  })
  it('formatNumber shows at most 15 significant digits', () => {
    expect(formatNumber(1e15 + 0.25)).toBe('1.00000000000000e15')
    expect(formatNumber(123456789.123456)).toBe('123,456,789.123456')
  })
})

describe('4. a result too long to show exactly is scientific, never invented zeros (ADR-014 addendum)', () => {
  const cases: Array<[sheet: string, rowsShown: string[], total: string[]]> = [
    ['2^60', ['1.15292150460685e18'], ['1.15292150460685e18']],
    ['-(2^60)', ['-1.15292150460685e18'], ['-1.15292150460685e18']],
    ['1e300', ['1.00000000000000e300'], ['1.00000000000000e300']],
    // exact within 15 digits: grouped
    ['1e15', ['1,000,000,000,000,000'], ['1,000,000,000,000,000']],
    ['123456789012345', ['123,456,789,012,345'], ['123,456,789,012,345']],
    ['1e21', ['1,000,000,000,000,000,000,000'], ['1,000,000,000,000,000,000,000']],
    ['123456789012345 * 100', ['12,345,678,901,234,500'], ['12,345,678,901,234,500']],
    ['123456789.123456', ['123,456,789.123456'], ['123,456,789.123456']],
    // money, measurements and totals follow the same rule
    ['$(2^60)', ['1.15292150460685e18 USD'], ['1.15292150460685e18 USD']],
    ['$1e15 + $0.3', ['1.00000000000000e15 USD'], ['1.00000000000000e15 USD']],
    ['$123456789012.34', ['123,456,789,012.34 USD'], ['123,456,789,012.34 USD']],
    ['(2^60) m', ['1.15292150460685e18 m'], ['1.15292150460685e18 m']],
    ['2^59\n2^59', ['5.76460752303424e17', '5.76460752303424e17'], ['1.15292150460685e18']],
    ['5e17\n5e17', ['500,000,000,000,000,000', '500,000,000,000,000,000'], ['1,000,000,000,000,000,000']],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(14)
  })
  it.each(cases)('%s', (sheet, rowsShown, total) => {
    expect(rows(sheet)).toEqual(rowsShown)
    expect(totals(sheet)).toEqual(total)
  })
  it('is worded', () => {
    expect(describeError('Too many digits to calculate exactly: 9007199254740993', '9,007,199,254,740,993')).toEqual({
      reason: 'Too many digits to calculate exactly',
      nextStep: 'JotCalc keeps 15 significant digits. Round 9007199254740993 to 15 digits or fewer.',
      token: null,
    })
  })
})

describe('3b. round and roundTo round half away from zero', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['round(-2.5)', '-3'],
    ['round(-2.4)', '-2'],
    ['round(2.5)', '3'],
    ['round(2.4)', '2'],
    ['roundTo(1.005, 2)', '1.01'],
    ['roundTo(-1.005, 2)', '-1.01'],
    ['roundTo(1250, -2)', '1,300'],
    ['roundTo(-1250, -2)', '-1,300'],
    ['round(-5.5 kg)', '-6 kg'],
    ['roundTo(-5.45 kg, 1)', '-5.5 kg'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(10)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
})

describe('3c. a time never takes a plain number; other kinds keep the one-unit rule', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['max(1 h, 2)', '!Time needs a unit: 2 (h)'],
    ['min(2, 30 min)', '!Time needs a unit: 2 (min)'],
    ['1 h > 30', '!Time needs a unit: 30 (h)'],
    ['30 < 1 h', '!Time needs a unit: 30 (h)'],
    ['90 min % 7', '!Time needs a unit: 7 (min)'],
    ['90 min > 45 min', '1'],
    ['max(1 h, 90 min)', '90 min'],
    ['max(5 m, 2)', '5 m'],
    ['5 kg > 3', '1'],
    ['5 km + 500 m > 3', '!Needs a unit: 3 (km, m)'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(10)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed', () => {
    const text = typed('max(1 h, 2) ')
    expect(text).toBe('max(1 h, 2)')
    expect(outcome(text)).toBe('!Time needs a unit: 2 (h)')
  })
})

describe('5. a huge time splits exactly and keeps three parts (QA round 4, ADR-025 addendum)', () => {
  // [sheet, row, TOTAL]; `+ 0 s` makes the row a computed (composite) time
  const cases: Array<[sheet: string, row: string, total: string]> = [
    ['1e17 s + 0 s', '1,157,407,407,407 days 9 h 47 min', '1,157,407,407,407 days 9 h 47 min'],
    ['(2^60) s', '13,343,998,895,912 days 13 h 56 min', '13,343,998,895,912 days 13 h 56 min'],
    ['1e20 s + 0 s', '1.15740740740741e15 days', '1.15740740740741e15 days'],
    ['-(1e17 s) + 0 s', '-1,157,407,407,407 days 9 h 47 min', '-1,157,407,407,407 days 9 h 47 min'],
    ['8000000 s + 0 s', '92 days 14 h 13 min', '92 days 14 h 13 min'],
    ['2 days 3 h 59 min 50 s', '2 days 4 h', '2 days 4 h'],
    ['1 h 29 min 40 s', '1 h 29 min 40 s', '1 h 29 min 40 s'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(7)
  })
  it.each(cases)('%s', (sheet, row, total) => {
    expect(outcome(sheet)).toBe(row)
    expect(totals(sheet)).toEqual([total])
  })
  it('typed rows total exactly', () => {
    expect(totals('1e17 s')).toEqual(['1,157,407,407,407 days 9 h 47 min'])
    expect(totals('1e17 s\n1e17 s')).toEqual(['2,314,814,814,814 days 19 h 33 min'])
    expect(totals('1e20 s')).toEqual(['1.15740740740741e15 days'])
  })
})

describe('6. diffDays is a day quantity (QA round 4, ADR-018 addendum)', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['diffDays(2026-12-15, 2026-12-25)', '10 days'],
    ['diffDays(2026-12-15, 2026-12-25) + 1 day', '11 days'],
    ['diffDays(2026-12-15, 2026-12-25) - 1 week', '3 days'],
    ['diffDays(2026-12-15, 2026-12-25) + 1', '!Time needs a unit: 1 (day)'],
    ['diffDays(2026-12-15, 2026-12-25) to h', '240 h'],
    ['d = diffDays(2026-12-15, 2026-12-25)\nd + 1 day', '11 days'],
    // × 24 is refused, not 240 days (§7, Solar-io 2026-10-01); other numbers scale
    ['diffDays(2026-12-15, 2026-12-25) * 24', '!Days times 24: 10 days × 24'],
    // dates themselves still don't compare (an honest refusal)
    ['2026-12-25 > 2026-12-15', '!Date arithmetic: add days, weeks, months or years to a date'],
    ['max(2026-12-25, 2026-12-15)', '!Date arithmetic: add days, weeks, months or years to a date'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(9)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed', () => {
    const text = typed('diffDays(2026-12-15, 2026-12-25) + 1 day ')
    expect(text).toBe('diffDays(2026-12-15, 2026-12-25) + 1 day')
    expect(outcome(text)).toBe('11 days')
  })
})

describe('7. a day count × 24 is refused; hours come from `to h` (Solar-io 2026-10-01, ADR-018 addendum)', () => {
  const refusal = (n: string) => `!Days times 24: ${n} days × 24`
  const cases: Array<[sheet: string, expected: string]> = [
    ['diffDays(date("2026-12-15"), date("2026-12-25")) * 24', refusal('10')],
    ['24 * diffDays(date("2026-12-15"), date("2026-12-25"))', refusal('10')],
    ['d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd × 24', refusal('10')],
    ['x = days until 12/25/2026\nx × 24', refusal('86')],
    ['x = days since 1/1/2026\n24 × x', refusal('272')],
    ['3 days × 24', refusal('3')],
    ['3 d * 24', refusal('3')],
    // unchanged
    ['3 days × 2', '6 days'],
    ['diffDays(date("2026-12-15"), date("2026-12-25")) to h', '240 h'],
    ['2 h × 24', '2 days'],
    ['2 h × 24 to h', '48 h'],
    ['24 × 5 kg', '120 kg'],
    ['10 × 24', '240'],
    ['1 week × 24', '168 days'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(14)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed key by key: the editor turns * into ×, and it is still refused', () => {
    const text = typed('d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd*24 ')
    expect(text).toBe('d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd × 24')
    expect(outcome(text)).toBe(refusal('10'))
  })
  it('typed 3 days*24 is refused', () => {
    const text = typed('3 days*24 ')
    expect(text).toBe('3 days × 24')
    expect(outcome(text)).toBe(refusal('3'))
  })
  it('is worded for people', () => {
    expect(describeError('Days times 24: 10 days × 24', 'diffDays(a, b) * 24')).toEqual({
      reason: 'A day count times 24 is still in days',
      nextStep: 'To get hours, convert it instead, as in d to h.',
      token: null,
    })
  })
})

describe('8. a day count ÷ 7 is refused; weeks come from `to weeks` (Solar-io 2026-10-01, ADR-018 addendum)', () => {
  const refusal = (n: string) => `!Days divided by 7: ${n} days / 7`
  const cases: Array<[sheet: string, expected: string]> = [
    ['diffDays(date("2026-12-15"), date("2026-12-25")) / 7', refusal('10')],
    ['d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd ÷ 7', refusal('10')],
    ['x = days until 12/25/2026\nx ÷ 7', refusal('86')],
    ['x = days since 1/1/2026\nx / 7', refusal('272')],
    ['14 days / 7', refusal('14')],
    // unchanged
    ['14 days / 2', '7 days'],
    ['d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd to weeks', '1.43 weeks'],
    ['7 / 14 days', '!Number divided by a unit: 7 / day'],
    ['2 weeks / 7', '2 days'],
    ['70 / 7', '10'],
    ['10 min / 7', '1 min 26 s'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(11)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
  it('typed key by key: the editor turns / into ÷, and it is still refused', () => {
    const text = typed('d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd/7 ')
    expect(text).toBe('d = diffDays(date("2026-12-15"), date("2026-12-25"))\nd ÷ 7')
    expect(outcome(text)).toBe(refusal('10'))
  })
  it('typed 14 days/7 is refused', () => {
    const text = typed('14 days/7 ')
    expect(text).toBe('14 days ÷ 7')
    expect(outcome(text)).toBe(refusal('14'))
  })
  it('typed 10/7 beside a day count is a plain division, not a date', () => {
    const text = typed('x = 10 days\n10/7 ')
    expect(text).toBe('x = 10 days\n10 ÷ 7')
    expect(outcome(text)).toBe('1.428571')
  })
  it('is worded for people', () => {
    expect(describeError('Days divided by 7: 10 days / 7', 'diffDays(a, b) / 7')).toEqual({
      reason: 'A day count divided by 7 is still in days',
      nextStep: 'To get weeks, convert it instead, as in d to weeks.',
      token: null,
    })
  })
})
