import { describe, expect, it } from 'vitest'
import { quantify, splitTarget } from '../../src/modules/engine/quantify'
import { functionArity } from '../../src/modules/engine/evaluate'

/** The lexical pass (design §5.3): the text the parser receives, and the lexing refusals */

const options = (assigned: string[] = []) => ({
  assigned: new Set(assigned),
  isFunction: (name: string) => functionArity(name) !== null,
})

function lexed(expr: string, assigned: string[] = []): string {
  try {
    return quantify(expr, options(assigned)).expr
  } catch (error) {
    return `!${(error as Error).message}`
  }
}

describe('quantify rewrites', () => {
  const rows: Array<[expr: string, out: string]> = [
    ['48 in', '_q(48, "in")'],
    ['60km/h', '_q(60, "km/h")'],
    ['100 km / h', '_q(100, "km/h")'],
    ['100 °F', '_q(100, "degF")'],
    ['5 kg + 3 lb', '_q(5, "kg") + _q(3, "lb")'],
    ['5 feet 3 inches', '(_q(5, "ft") + _q(3, "in"))'],
    ['1 h 30 min', '(_q(1, "h") + _q(30, "min"))'],
    ['$5', '_q(5, "USD")'],
    ['€-5', '_q(-5, "EUR")'],
    ['5$', '_q(5, "USD")'],
    ['50 €', '_q(50, "EUR")'],
    ['$rate', '_cur("USD", rate)'],
    ['$(1000 + 1)', '_cur("USD", (1000 + 1))'],
    ['$max(1, 2)', '_cur("USD", max(1, 2))'],
    ['0.5 BTC', '_q(0.5, "BTC")'],
    ['2 * BTC', '2 * _q(1, "BTC")'],
    ['$25/h', '(_q(25, "USD") / _q(1, "h"))'],
    ['25 USD/h', '(_q(25, "USD") / _q(1, "h"))'],
    ['$25 per hour', '(_q(25, "USD") / _q(1, "h"))'],
    ['5 km per h', '(_q(5, "km") / _q(1, "h"))'],
    ['x per h', 'x / _q(1, "h")'],
    ['(10 / 3) m', '(10 / 3) * _q(1, "m")'],
    ['sin(90°)', 'sin(_q(90, "deg"))'],
    ['500 GB / 10 MB/s', '_q(500, "GB") / _q(10, "MB/s")'],
    ['8 L/100km', '_q(8, "L/100km")'],
    ['3 fl oz', '_q(3, "fl oz")'],
    ['date("2026-12-25 in")', 'date("2026-12-25 in")'],
    ['x * 2', 'x * 2'],
    ['line3 * 2', 'line3 * 2'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(29)
  })
  it.each(rows)('%s', (expr, out) => {
    expect(lexed(expr, ['x', 'rate'])).toBe(out)
  })

  it('a unit after a number is a unit even when the sheet has a name like it', () => {
    expect(lexed('3 h', ['h'])).toBe('_q(3, "h")')
    expect(lexed('h * 2', ['h'])).toBe('h * 2')
  })

  it('collects the unit keys and the names the line reads', () => {
    const result = quantify('$25/h + wage * 2 km', options(['wage']))
    expect([...result.unitKeys]).toEqual(['USD', 'h', 'km'])
    expect([...result.names]).toEqual(['wage'])
  })
})

describe('quantify refusals', () => {
  const rows: Array<[expr: string, error: string]> = [
    ['kg + m', '!Unit without a number: kg'],
    ['5 kg 3 m', '!Units side by side: kg m'],
    ['12 for lunch', '!Unknown unit for'],
    ['10 M', '!Unknown unit M'],
    ['5 k', '!Unknown unit k'],
    ['60 fps', '!Unknown unit fps'],
    ['1 mw', '!Ambiguous unit: mw (mW milliwatts, MW megawatts)'],
    ['$25 per lunch', '!Unknown unit per'],
    ['5 MM', '!Unknown unit MM'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(9)
  })
  it.each(rows)('%s', (expr, error) => {
    expect(lexed(expr)).toBe(error)
  })

  it('a single letter is left to the parser (a name being typed)', () => {
    expect(lexed('5 + s')).toBe('5 + s')
    expect(lexed('5 x')).toBe('5 x')
  })
})

describe('splitTarget', () => {
  const rows: Array<[expr: string, body: string, target: string | null]> = [
    ['48 in to cm', '48 in', 'cm'],
    ['12 in in cm', '12 in', 'cm'],
    ['5 in EUR', '5', 'EUR'],
    ['x as km', 'x', 'km'],
    ['60 mph to km / h', '60 mph', 'km/h'],
    ['$25/h to / day', '$25/h', '/day'],
    ['€150/day in $ / day', '€150/day', 'USD/day'],
    ['48 in', '48 in', null],
    ['5 in + 3 in', '5 in + 3 in', null],
    ['100 km in m', '100 km', 'm'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(10)
  })
  it.each(rows)('%s', (expr, body, key) => {
    const split = splitTarget(expr)
    expect(split.expr).toBe(body)
    expect(split.targetKey).toBe(key)
  })

  it('a conversion anywhere but the end is refused', () => {
    expect(() => splitTarget('5 km to m / 1000')).toThrow('Conversion must end the line')
    expect(() => splitTarget('(5 km to m) / 1000')).toThrow('Conversion must end the line')
    expect(() => splitTarget('5 km as m + 1')).toThrow('Conversion must end the line')
  })
})
