import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument, formatCurrency, roundFiat } from '../../src/modules/engine/evaluate'
import type { LineResult } from '../../src/modules/engine/types'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { deriveSummary, formatTotal } from '../../src/lib/summary'
import { selectionAverage, selectionStats } from '../../src/lib/selectionStats'
import { describeError } from '../../src/lib/errorWording'
import { changeEdit, deleteBackward, deleteForward, insertText } from '../../src/lib/editPipeline'

/**
 * Unit-math QA round 2 (2026-10-01). Every expectation is a literal. A row
 * reads `display unit` or `!error`; sheets separate lines with `\n`. Typed
 * rows go key by key through the ledger's pipeline (`insertText`), because
 * the engine reads the editor's text, not the keys.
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

/** The summary TOTAL of a sheet, as the panel shows each unit */
function totals(text: string): string[] {
  const summary = deriveSummary(evaluateDocument(text.split('\n')).lines, null)
  return summary.totals.map((total) => Object.values(formatTotal(total)).filter(Boolean).join(' '))
}

describe('1. a fiat row and its TOTAL round the same number the same way (ADR-017 addendum)', () => {
  const cases: Array<[name: string, sheet: string, rowsShown: string[], total: string[]]> = [
    ['$1.005', '$1.005', ['1.01 USD'], ['1.01 USD']],
    ['two $1.005 rows', '$1.005\n$1.005', ['1.01 USD', '1.01 USD'], ['2.02 USD']],
    ['$2.675', '$2.675', ['2.68 USD'], ['2.68 USD']],
    ['$0.015', '$0.015', ['0.02 USD'], ['0.02 USD']],
    ['three $10 / 3 rows', '$10 / 3\n$10 / 3\n$10 / 3', ['3.33 USD', '3.33 USD', '3.33 USD'], ['9.99 USD']],
    ['-$1.005 rounds away from zero', '-$1.005', ['-1.01 USD'], ['-1.01 USD']],
    ['$1.004 rounds down', '$1.004', ['1.00 USD'], ['1.00 USD']],
    ['sub-cent: 1 JPY to USD', '1 JPY to USD', ['0.0064 USD'], ['0.0064 USD']],
    ['sub-cent half: $0.00645', '$0.00645', ['0.0065 USD'], ['0.0065 USD']],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(9)
  })
  it.each(cases)('%s', (_name, sheet, rowsShown, total) => {
    expect(rows(sheet)).toEqual(rowsShown)
    expect(totals(sheet)).toEqual(total)
  })

  it('the row and magnitude come from one rounding', () => {
    const line = lastLine('$1.005')
    expect(line.display).toBe('1.01')
    expect(line.magnitude).toBe(1.01)
    expect(roundFiat(1.005)).toBe(1.01)
    expect(roundFiat(2.675)).toBe(2.68)
    expect(roundFiat(0.015)).toBe(0.02)
    expect(formatCurrency(1.005)).toBe('1.01')
    expect(formatCurrency(0.015)).toBe('0.02')
  })

  it('a rate row rounds the same way', () => {
    expect(outcome('$1.005/h')).toBe('1.01 USD/h')
  })
})

describe('2. a plain number added to a time is refused (ADR-018 addendum)', () => {
  type TypedRow = [name: string, keys: string, editorText: string, expected: string]
  const typedRows: TypedRow[] = [
    ['12/25 + 1 day', '12/25 + 1 day ', '12 ÷ 25 + 1 day', '!Time needs a unit: 0.48 (days)'],
    ['3/4 + 1 day', '3/4 + 1 day ', '3 ÷ 4 + 1 day', '!Time needs a unit: 0.75 (days)'],
    ['1/2 + 1 h', '1/2 + 1 h ', '1 ÷ 2 + 1 h', '!Time needs a unit: 0.5 (h)'],
    ['90 min + 5', '90 min + 5 ', '90 min + 5', '!Time needs a unit: 5 (min)'],
    ['5 - 90 min', '5 - 90 min ', '5 − 90 min', '!Time needs a unit: 5 (min)'],
    ['1 day - 1', '1 day - 1 ', '1 day − 1', '!Time needs a unit: 1 (day)'],
    ['3 months + 1', '3 months + 1 ', '3 months + 1', '!Time needs a unit: 1 (month)'],
    // still allowed
    ['2 h × 3', '2 h * 3 ', '2 h × 3', '6 h'],
    ['10 min / 7', '10 min / 7 ', '10 min ÷ 7', '1 min 26 s'],
    ['3 × 2 h', '3 * 2 h ', '3 × 2 h', '6 h'],
    ['1 h + 30 min', '1 h + 30 min ', '1 h + 30 min', '1 h 30 min'],
    ['1 h + 10%', '1 h + 10% ', '1 h + 10%', '1 h 6 min'],
    ['5 m + 1', '5 m + 1 ', '5 m + 1', '6 m'],
    ['$5 + 1', '$5 + 1 ', '$5 + 1', '6.00 USD'],
    ['100 °F + 1', '100 °F + 1 ', '100 °F + 1', '101 °F'],
  ]
  it('has every typed row', () => {
    expect(typedRows).toHaveLength(15)
  })
  it.each(typedRows)('typed %s', (_name, keys, editorText, expected) => {
    const text = typed(keys)
    expect(text).toBe(editorText)
    expect(outcome(text)).toBe(expected)
  })

  const rawRows: Array<[sheet: string, expected: string]> = [
    ['12/25 + 1 day', '!Time needs a unit: 0.48 (days)'],
    ['3/4 + 1 day', '!Time needs a unit: 0.75 (days)'],
    ['1/2 + 1 h', '!Time needs a unit: 0.5 (h)'],
    ['t = 90 min\nt + 5', '!Time needs a unit: 5 (min)'],
    ['wage = $25/h\nwage + 5', '30.00 USD/h'],
  ]
  it.each(rawRows)('raw %s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })

  it('a date plus a time stays date arithmetic', () => {
    expect(outcome('today + 2h')).toBe('!Date arithmetic: add days, weeks, months or years to a date')
    expect(outcome('start = Oct 12 2026\nd = 3 days\nstart + d')).toBe('!Date arithmetic: add days, weeks, months or years to a date')
  })

  it('is worded with the unit to give', () => {
    expect(describeError('Time needs a unit: 0.48 (days)', '12 ÷ 25 + 1 day')).toEqual({
      reason: "0.48 has no unit, and a time won't guess one",
      nextStep: 'Give 0.48 a unit, as in 0.48 days.',
      token: null,
    })
  })
})

describe('3. plain arithmetic and totals have no float noise', () => {
  const cases: Array<[sheet: string, expected: string]> = [
    ['0.1 + 0.2 - 0.3', '0'],
    ['0.1 + 0.2', '0.3'],
    ['1.1 * 3', '3.3'],
    ['0.3 - 0.1', '0.2'],
    ['0.69 / 0.1', '6.9'],
    ['1/3', '0.333333'],
    ['2/3', '0.666667'],
    ['10/0', "!Can't divide by zero"],
    ['2^0.5', '1.414214'],
    ['(5 > 3) + 1', '2'],
    ['100 + 20%', '120'],
    ['1e300 * 1e300', '!Not a finite number'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(12)
  })
  it.each(cases)('%s', (sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })

  it('the exact value, not only the display', () => {
    expect(lastLine('0.1 + 0.2').value).toBe(0.3)
    expect(lastLine('0.1 + 0.2 - 0.3').value).toBe(0)
    expect(lastLine('1.1 * 3').value).toBe(3.3)
    // binary: 0.19999999999999998 and 6.8999999999999995
    expect(lastLine('0.3 - 0.1').value).toBe(0.2)
    expect(lastLine('0.69 / 0.1').value).toBe(6.9)
  })

  it('totals add in decimal', () => {
    expect(totals('0.1 kg\n0.2 kg\n-0.3 kg')).toEqual(['0 kg'])
    expect(totals('$0.1\n$0.2\n-$0.3')).toEqual(['0.00 USD'])
    expect(totals('0.1\n0.2\n-0.3')).toEqual(['0'])
    expect(evaluateDocument(['0.1', '0.2', '-0.3']).runningTotal).toBe(0)
  })

  it('a selection sums and averages in decimal', () => {
    const lines = evaluateDocument(['0.1 kg', '0.2 kg', '-0.3 kg', '0.1', '0.1', '0.1']).lines
    expect(selectionStats(lines, 0, 2).totals).toEqual([{ unit: 'kg', sum: 0, count: 3 }])
    // 0.3 / 3 in binary is 0.09999999999999999
    expect(selectionAverage(selectionStats(lines, 3, 5))).toBe(0.1)
  })
})

describe('5. text inside double quotes is left exactly as typed', () => {
  const quoted = '"2,150.00 USD"'
  it('typed key by key', () => {
    expect(typed('"2,150.00 USD"')).toBe('"2,150.00 USD"')
    expect(typed('x = "2,150.00 USD" + 1000')).toBe('x = "2,150.00 USD" + 1,000')
    expect(typed('"1,5"')).toBe('"1,5"')
  })
  it('a point typed after a quoted group', () => {
    expect(insertText('"2,150 USD"', 6, 6, '.').content).toBe('"2,150. USD"')
  })
  it('Backspace and Delete next to a quoted comma remove the comma itself', () => {
    expect(deleteBackward(quoted, 3, 3).content).toBe('"2150.00 USD"')
    expect(deleteForward(quoted, 2, 2).content).toBe('"2150.00 USD"')
  })
  it('Backspace, Delete and a cut inside a quoted number do not regroup it', () => {
    expect(deleteBackward(quoted, 6, 6).content).toBe('"2,15.00 USD"')
    expect(deleteForward(quoted, 4, 4).content).toBe('"2,10.00 USD"')
    expect(insertText(quoted, 4, 5, '').content).toBe('"2,10.00 USD"')
    expect(changeEdit(quoted, 4, 5, '"2,10.00 USD"', 4).content).toBe('"2,10.00 USD"')
  })
  it('a dash typed after a grouped year inside quotes keeps the comma', () => {
    expect(insertText('"x 2,026"', 8, 8, '-').content).toBe('"x 2,026-"')
  })
  it('outside quotes the editor still regroups', () => {
    expect(deleteBackward('2,150', 3, 3).content).toBe('250')
    expect(insertText('10,000', 4, 4, '.').content).toBe('100.00')
  })
})

describe('6. a typed short-year date says how to divide', () => {
  it.each([
    ['1/2/12 ', '1/2/12'],
    ['6/3/10 ', '6/3/10'],
  ])('%s', (keys, editorText) => {
    const text = typed(keys)
    expect(text).toBe(editorText)
    const line = lastLine(text)
    expect(line.error).toBe(`Date with a short year: ${editorText}`)
    expect(describeError(line.error as string, text).nextStep).toBe(
      'Write the year in full (12/25/2026), or put spaces around / to divide.',
    )
  })
})

describe('4. lowercase rates are worded with both readings', () => {
  it('pb/s', () => {
    expect(describeError('Ambiguous unit: pb/s (PB/s petabytes/s, Pb/s petabits/s)', '5 pb ÷ s')).toEqual({
      reason: 'pb/s could be PB/s (petabytes per second) or Pb/s (petabits per second)',
      nextStep: 'Write Pb/s for petabits, or PB/s for petabytes.',
      token: null,
    })
  })
  it('mb per s', () => {
    expect(describeError('Ambiguous unit: mb per s (MB/s megabytes/s, Mbps megabits/s)', '5 mb per s')).toEqual({
      reason: 'mb per s could be MB/s (megabytes per second) or Mbps (megabits per second)',
      nextStep: 'Write mbps or Mbps for megabits, or MB/s for megabytes.',
      token: 'mb per s',
    })
  })
  it('kb per hour', () => {
    expect(describeError('Ambiguous unit: kb per hour (kB/h kilobytes/h, kbit/h kilobits/h)', '5 kb per hour')).toEqual({
      reason: 'kb per hour could be kB/h (kilobytes per hour) or kbit/h (kilobits per hour)',
      nextStep: 'Write kbit/h for kilobits, or kB/h for kilobytes.',
      token: 'kb per hour',
    })
  })
})
