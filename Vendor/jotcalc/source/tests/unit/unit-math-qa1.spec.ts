import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import type { LineResult } from '../../src/modules/engine/types'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { resolveUnit } from '../../src/modules/engine/units'
import { deriveSummary, formatTotal, NOT_ADDED_CAPTION, summaryCaption } from '../../src/lib/summary'
import { describeError } from '../../src/lib/errorWording'
import { insertText } from '../../src/lib/editPipeline'
import { tokenizeLine } from '../../src/lib/tokenize'

/**
 * Unit-math QA round 1 (2026-10-01). Every expectation is a literal. A row
 * reads `display unit` or `!error`; sheets separate lines with `\n`; typed
 * rows go key by key through the ledger's pipeline (`insertText`), because
 * the engine reads the editor's text.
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

function typed(keys: string): string {
  let state = { content: '', caret: 0 }
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state.content.trimEnd()
}

function totals(text: string): string[] {
  const summary = deriveSummary(evaluateDocument(text.split('\n')).lines, null)
  return summary.totals.map((total) => Object.values(formatTotal(total)).filter(Boolean).join(' '))
}
const caption = (text: string) => summaryCaption(deriveSummary(evaluateDocument(text.split('\n')).lines, null))

type Row = [id: string, sheet: string, expected: string]
function table(rows: Row[], count: number) {
  it('has every row', () => {
    expect(rows).toHaveLength(count)
  })
  it.each(rows)('%s', (_id, sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
}

type TypedRow = [id: string, keys: string, editorText: string, expected: string]
function typedTable(rows: TypedRow[], count: number) {
  it('has every row', () => {
    expect(rows).toHaveLength(count)
  })
  it.each(rows)('%s', (_id, keys, editorText, expected) => {
    const text = typed(keys)
    expect(text).toBe(editorText)
    expect(outcome(text)).toBe(expected)
  })
}

describe('1. bits and bytes in every rate spelling', () => {
  // prefix × b/B × `ps` / `/s`; null is "not a unit", `ambiguous` is refused with both readings
  const rows: Array<[spelling: string, key: string | null | 'ambiguous']> = [
    ['bps', 'bps'], ['Bps', 'B/s'], ['bit/s', 'bps'], ['B/s', 'B/s'],
    ['kbps', 'kbps'], ['Kbps', 'kbps'], ['kBps', 'kB/s'], ['KBps', 'kB/s'],
    ['kb/s', 'ambiguous'], ['Kb/s', 'kbps'], ['kB/s', 'kB/s'], ['KB/s', 'kB/s'], ['KBPS', 'ambiguous'],
    ['mbps', 'Mbps'], ['Mbps', 'Mbps'], ['MBps', 'MB/s'], ['mBps', null],
    ['mb/s', 'ambiguous'], ['Mb/s', 'Mbps'], ['MB/s', 'MB/s'], ['mB/s', null], ['MBPS', 'ambiguous'],
    ['gbps', 'Gbps'], ['Gbps', 'Gbps'], ['GBps', 'GB/s'], ['gBps', null],
    ['gb/s', 'ambiguous'], ['Gb/s', 'Gbps'], ['GB/s', 'GB/s'], ['gB/s', null], ['GBPS', 'ambiguous'],
    ['tbps', 'Tbps'], ['Tbps', 'Tbps'], ['TBps', 'TB/s'], ['tBps', null],
    ['tb/s', 'ambiguous'], ['Tb/s', 'Tbps'], ['TB/s', 'TB/s'], ['tB/s', null], ['TBPS', 'ambiguous'],
    ['Mbit/s', 'Mbps'], ['Gbit/s', 'Gbps'],
    // a capital B anywhere is bytes, so a bit spelling with one is no unit
    ['MBit/s', null], ['KBIT', null], ['GBit', null], ['mbit/s', null],
    // QA round 2: every lowercase size over a time is refused, not only k/m/g/t per second
    ['pb/s', 'ambiguous'], ['kb/min', 'ambiguous'], ['mb/h', 'ambiguous'], ['gb/day', 'ambiguous'],
    // a lowercase size over something that is not a time is no rate
    ['mb/kg', null],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(51)
  })
  it.each(rows)('%s', (spelling, key) => {
    if (key === 'ambiguous') {
      expect(() => resolveUnit(spelling)).toThrow(`Ambiguous unit: ${spelling} (`)
      return
    }
    expect(resolveUnit(spelling)?.key ?? null).toBe(key)
  })

  table(
    [
      ['5 Mb/s', '5 Mb/s', '5 Mbps'],
      ['5 Mb/s to MB/s', '5 Mb/s to MB/s', '0.625 MB/s'],
      ['5 Mb/s to Mbps', '5 Mb/s to Mbps', '5 Mbps'],
      ['transfer at Mb/s', '500 GB at 100 Mb/s', '11 h 6 min 40 s'],
      ['5 MB/s', '5 MB/s', '5 MB/s'],
      ['5 Gb/s to Gbps', '5 Gb/s to Gbps', '5 Gbps'],
      ['5 Kb/s to bps', '5 Kb/s to bps', '5,000 bps'],
      ['lowercase mb/s', '10 mb/s', '!Ambiguous unit: mb/s (MB/s megabytes/s, Mbps megabits/s)'],
      // QA round 2: the slash and `per` forms of every lowercase size are refused alike
      ['lowercase pb/s', '5 pb/s', '!Ambiguous unit: pb/s (PB/s petabytes/s, Pb/s petabits/s)'],
      ['mb per s', '5 mb per s', '!Ambiguous unit: mb per s (MB/s megabytes/s, Mbps megabits/s)'],
      ['pb per s', '5 pb per s', '!Ambiguous unit: pb per s (PB/s petabytes/s, Pb/s petabits/s)'],
      ['gb per second', '5 gb per second', '!Ambiguous unit: gb per second (GB/s gigabytes/s, Gbps gigabits/s)'],
      ['kb per hour', '5 kb per hour', '!Ambiguous unit: kb per hour (kB/h kilobytes/h, kbit/h kilobits/h)'],
      ['tb/min', '5 tb/min', '!Ambiguous unit: tb/min (TB/min terabytes/min, Tb/min terabits/min)'],
      ['a lowercase target', '5 MB/s to pb/s', '!Ambiguous unit: pb/s (PB/s petabytes/s, Pb/s petabits/s)'],
      // unchanged: capitals decide, lowercase mbps is bits, a lowercase size alone is bytes
      ['PB/s', '5 PB/s', '5 PB/s'],
      ['Pb/s', '5 Pb/s', '5 Pbps'],
      ['PB/s to Pb/s (QA round 3)', '5 PB/s to Pb/s', '40 Pbps'],
      ['Pb/s to PB/s', '5 Pb/s to PB/s', '0.625 PB/s'],
      ['PB/s in Pbps', '5 PB/s in Pbps', '40 Pbps'],
      ['MB per s', '5 MB per s', '5 MB/s'],
      ['Mb per s', '5 Mb per s', '5 Mbps'],
      ['mbps', '5 mbps', '5 Mbps'],
      ['gbps', '5 gbps', '5 Gbps'],
      ['pb alone', '5 pb', '5 PB'],
      ['mb divided by a number', '5 mb / 2', '2.5 MB'],
      ['a price per mb', '$5 per mb', '5.00 USD/MB'],
    ],
    27,
  )

  typedTable(
    [
      ['5 Mb/s', '5 Mb/s ', '5 Mb ÷ s', '5 Mbps'],
      ['transfer', '500 GB at 100 Mb/s ', '500 GB at 100 Mb ÷ s', '11 h 6 min 40 s'],
      ['5 Mb/s to MB/s', '5 Mb/s to MB/s ', '5 Mb ÷ s to MB ÷ s', '0.625 MB/s'],
      // QA round 2, as the editor writes them
      ['5 pb/s', '5 pb/s ', '5 pb ÷ s', '!Ambiguous unit: pb/s (PB/s petabytes/s, Pb/s petabits/s)'],
      ['5 mb per s', '5 mb per s ', '5 mb per s', '!Ambiguous unit: mb per s (MB/s megabytes/s, Mbps megabits/s)'],
      ['5 gb per second', '5 gb per second ', '5 gb per second', '!Ambiguous unit: gb per second (GB/s gigabytes/s, Gbps gigabits/s)'],
    ],
    6,
  )
})

describe('2. a date-shaped run is never spaced into division', () => {
  typedTable(
    [
      ['short year plus a span', '12/25/26 + 1 week ', '12/25/26 + 1 week', '!Date with a short year: 12/25/26'],
      ['three-digit year plus a span', '12/25/202 + 1 week ', '12/25/202 + 1 week', '!Date with a short year: 12/25/202'],
      ['ISO with a three-digit year', '202-12-25 + 1 week ', '202-12-25 + 1 week', '!Date with a short year: 202-12-25'],
      ['ISO three-digit year alone', '202-12-25 ', '202-12-25', '!Date with a short year: 202-12-25'],
      ['a name holding one', 'due = 12/25/26\ndue + 1 week ', 'due = 12/25/26\ndue + 1 week', '!Line 1 has an error, so due has no value'],
      ['a full date still takes a span', '12/25/2026 + 1 week ', '12/25/2026 + 1 week', 'Jan 1 2027'],
      ['a one-digit third part is division', '10/2/2 ', '10 ÷ 2 ÷ 2', '2.5'],
      ['division plus one', '1/2/3 + 1 ', '1 ÷ 2 ÷ 3 + 1', '1.166667'],
      ['spaced is division', '12 / 25 / 26 ', '12 ÷ 25 ÷ 26', '0.018462'],
      ['month 13 is division', '13/25/26 ', '13 ÷ 25 ÷ 26', '0.02'],
      ['ISO with month 13 is subtraction', '202-13-25 ', '202 − 13 − 25', '164'],
    ],
    11,
  )
})

describe('3. intensive quantities are never added', () => {
  const rows: Array<[id: string, sheet: string, totals: string[], caption: string]> = [
    ['temperatures', 'morning = 70 °F\nnoon = 72 °F', [], NOT_ADDED_CAPTION],
    ['speeds', '60 km/h\n50 km/h', [], NOT_ADDED_CAPTION],
    ['data rates', '10 MB/s\n5 MB/s', [], NOT_ADDED_CAPTION],
    ['fuel economy', '30 mpg\n25 mpg', [], NOT_ADDED_CAPTION],
    ['fuel consumption', '8 L/100km\n6 L/100km', [], NOT_ADDED_CAPTION],
    ['pressure', '1 bar\n2 bar', [], NOT_ADDED_CAPTION],
    ['an ad-hoc per-unit compound', '10 km / 30 min\n5 km / 30 min', [], NOT_ADDED_CAPTION],
    ['amounts beside a reading', '5 kg\n70 °F\n3 kg', ['8 kg'], '2 values.'],
    ['times still total', '30 min\n1 h', ['1 h 30 min'], '2 values.'],
    ['masses still total', '5 kg\n3 kg', ['8 kg'], '2 values.'],
    ['an empty sheet', '', [], 'No values yet.'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(11)
  })
  it.each(rows)('%s', (_id, sheet, expected, words) => {
    expect(totals(sheet)).toEqual(expected)
    expect(caption(sheet)).toBe(words)
  })

  it('a temperature still shows, with its unit key and no magnitude', () => {
    const line = lastLine('70 °F')
    expect(shown(line)).toBe('70 °F')
    expect(line.unitKey).toBe('degF')
    expect(line.magnitude).toBeUndefined()
  })

  it('a section of readings has no subtotal and no share', () => {
    const summary = deriveSummary(evaluateDocument(['## Weather', '70 °F', '72 °F', '## Shopping', '$10']).lines, null)
    expect(summary.sections.map((section) => section.totals.length)).toEqual([0, 1])
    expect(summary.sections.map((section) => section.share)).toEqual([null, 100])
  })
})

describe('4. a result exact to 4 decimals is shown exactly (ADR-009 addendum)', () => {
  table(
    [
      ['1 km + 4 m', '1 km + 4 m', '1.004 km'],
      ['5 kg to lb', '5 kg to lb', '11.02 lb'],
      ['1 in to cm', '1 in to cm', '2.54 cm'],
      ['1 ft + 3 in', '1 ft + 3 in', '1.25 ft'],
      ['1 ft + 1 in', '1 ft + 1 in', '1.08 ft'],
      ['0.0625 kg', '0.125 kg / 2', '0.0625 kg'],
      ['0.1234 m exact', '0.1234 m * 1', '0.1234 m'],
      ['0.12345 m is not', '0.12345 m * 1', '0.123 m'],
    ],
    8,
  )

  it('magnitude is what is shown, so ten rows total 10.04 km', () => {
    expect(lastLine('1 km + 4 m').magnitude).toBe(1.004)
    expect(totals(Array.from({ length: 10 }, () => '1 km + 4 m').join('\n'))).toEqual(['10.04 km'])
  })
})

describe('5. a unit glued to a grouped number', () => {
  typedTable(
    [
      ['U8 typed', '1000kb to mb ', '1,000kb to mb', '1 MB'],
      ['grams', '1500g + 1kg ', '1,500g + 1kg', '2.5 kg'],
      ['metres', '5000m to km ', '5,000m to km', '5 km'],
      ['milliseconds', '1000ms to s ', '1,000ms to s', '1 s'],
      ['kilometres', '2500km ', '2,500km', '2,500 km'],
      ['watts', '1500W ', '1,500W', '1,500 W'],
    ],
    6,
  )
})

describe('6. a currency word after a number stays the currency', () => {
  table(
    [
      ['10 usd beside usd = 5', 'usd = 5\n10 usd', '10.00 USD'],
      ['the name itself is the variable', 'usd = 5\nusd * 2', '10'],
    ],
    2,
  )
})

describe('7. errors name the real problem', () => {
  const rows: Array<[id: string, sheet: string, error: string, reason: string, nextStep: string]> = [
    ['a conversion inside a line', '5 km in m + 10%', 'Conversion must end the line', 'A conversion has to end the line', 'Move it to the end, as in 5 km / 1000 to m.'],
    ['w is not watts', '1kw to w', 'Unknown unit w', 'w is not a unit JotCalc knows', 'Unit symbols are case-sensitive: write W.'],
    ['sats', '1 BTC to sats', 'Unknown unit sats', 'sats is not a unit JotCalc knows', 'Check the spelling of the unit.'],
    ['a conversion of a conversion', '1 kg in g in mg', 'Conversion of a conversion', 'A line can convert only once', 'Keep the last conversion, as in 1 kg in mg.'],
    ['below absolute zero', '-300 C to K', 'Below absolute zero: -300 °C', '-300 °C is below absolute zero', 'Nothing is colder than 0 K (-273.15 °C, -459.67 °F). Check the number and the scale.'],
    ['lowercase c', '37 c', 'Ambiguous unit: c (°C Celsius, cup cups)', 'c could be °C (Celsius) or cup (cups)', 'Write C or °C for Celsius, or cup for cups.'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(6)
  })
  it.each(rows)('%s', (_id, sheet, error, reason, nextStep) => {
    const line = lastLine(sheet)
    expect(line.error).toBe(error)
    expect(describeError(error, sheet)).toMatchObject({ reason, nextStep })
  })

  table(
    [
      ['days until … to h works', 'days until 12/25/2026 to h', '2,064 h'],
      ['a variable named like a function', 'min = 3\nmin + 2', '5'],
      ['a variable named like a function, with units', 'min = $5\nmin * 2', '10.00 USD'],
      ['the function still works', 'min = 3\nmin(4, 9)', '4'],
      ['the unit min after a number is still minutes', 'min = 3\n2 h in min', '120 min'],
    ],
    5,
  )
})

describe('8. uncertain readings are refused', () => {
  table(
    [
      ['lowercase c', '37 c to f', '!Ambiguous unit: c (°C Celsius, cup cups)'],
      ['capital C is Celsius', '37 C to F', '98.6 °F'],
      ['°C is Celsius', '37 °C', '37 °C'],
      ['cup is a cup', '2 cup', '2 cups'],
      ['below absolute zero, converted', '-300 C to K', '!Below absolute zero: -300 °C'],
      ['below absolute zero, alone', '-300 C', '!Below absolute zero: -300 °C'],
      ['below absolute zero in Fahrenheit', '-500 F', '!Below absolute zero: -500 °F'],
      ['absolute zero itself', '-273.15 C to K', '0 K'],
      ['a comparison below absolute zero', '-500 F > 0 C', '!Below absolute zero: -500 °F'],
      ['minus zero', '-0 kg', '0 kg'],
      ['minus zero computed', '0 kg * -1', '0 kg'],
    ],
    11,
  )

  typedTable(
    [
      ['a quoted ISO date', 'date("2026-01-01") ', 'date("2026-01-01")', 'Jan 1 2026'],
      ['a quoted date with a span after', 'date("2026-01-01") + 1 week ', 'date("2026-01-01") + 1 week', 'Jan 8 2026'],
    ],
    2,
  )
})

describe('9. ink', () => {
  it('a name called with ( is a function, never a unit', () => {
    expect(tokenizeLine('min(1, 2)')[0]).toEqual({ text: 'min', kind: 'plain' })
    expect(tokenizeLine('5 min')[2]).toEqual({ text: 'min', kind: 'unit' })
    expect(tokenizeLine('day(3)')[0]).toEqual({ text: 'day', kind: 'plain' })
  })

  it('both words of a two-word unit are unit ink', () => {
    expect(tokenizeLine('5 fl oz').map((token) => token.kind)).toEqual(['number', 'plain', 'unit', 'plain', 'unit'])
    expect(tokenizeLine('12 sq ft').map((token) => token.kind)).toEqual(['number', 'plain', 'unit', 'plain', 'unit'])
    expect(tokenizeLine('100 square feet').map((token) => token.kind)).toEqual(['number', 'plain', 'unit', 'plain', 'unit'])
    // a unit followed by an ordinary word is one unit, not two
    expect(tokenizeLine('5 km in m').map((token) => token.kind)).toEqual(['number', 'plain', 'unit', 'plain', 'operator', 'plain', 'unit'])
  })
})
