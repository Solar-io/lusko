import { describe, expect, it } from 'vitest'
import { abbreviateError, evaluateDocument } from '../../src/modules/engine/evaluate'
import { currencyRates } from '../../src/modules/engine/currencyRates'

describe('display / unit split', () => {
  it('preserves source unit on a bare unit line', () => {
    const result = evaluateDocument(['48 in'])
    // value is the amount in the shown unit (ADR-20260930-018), not metres
    expect(result.lines[0].value).toBe(48)
    expect(result.lines[0].display).toBe('48')
    expect(result.lines[0].unit).toBe('in')
    expect(result.lines[0].kind).toBe('number')
  })

  it('preserves source unit on 2.5 gal', () => {
    const result = evaluateDocument(['2.5 gal'])
    expect(result.lines[0].value).toBe(2.5)
    expect(result.lines[0].display).toBe('2.5')
    expect(result.lines[0].unit).toBe('gal')
  })

  it('shows the conversion target on X unit to Y lines', () => {
    const result = evaluateDocument(['48 in to cm'])
    expect(result.lines[0].value).toBeCloseTo(121.92, 6)
    expect(result.lines[0].display).toBe('121.92')
    expect(result.lines[0].unit).toBe('cm')
  })

  it('formats $ lines as 2-decimal USD', () => {
    const result = evaluateDocument(['$148'])
    expect(result.lines[0].value).toBe(148)
    expect(result.lines[0].display).toBe('148.00')
    expect(result.lines[0].unit).toBe('USD')
  })

  it('maps the € symbol to EUR and £ to GBP', () => {
    const result = evaluateDocument(['€50', '£20'])
    expect(result.lines[0].display).toBe('50.00')
    expect(result.lines[0].unit).toBe('EUR')
    expect(result.lines[1].display).toBe('20.00')
    expect(result.lines[1].unit).toBe('GBP')
  })

  it('a crypto amount keeps its coin; `in USD` shows the dollar value', () => {
    const original = currencyRates.BTC
    currencyRates.BTC = 60000
    try {
      const result = evaluateDocument(['0.5 BTC', '0.5 BTC in USD'])
      expect(result.lines[0].value).toBe(30000)
      expect(result.lines[0].display).toBe('0.5')
      expect(result.lines[0].unit).toBe('BTC')
      expect(result.lines[1].value).toBe(30000)
      expect(result.lines[1].display).toBe('30,000.00')
      expect(result.lines[1].unit).toBe('USD')
    } finally {
      currencyRates.BTC = original
    }
  })

  it('mixed units take the larger unit (audit #5)', () => {
    const result = evaluateDocument(['5km + 500m'])
    expect(result.lines[0].value).toBe(5.5)
    expect(result.lines[0].display).toBe('5.5')
    expect(result.lines[0].unit).toBe('km')
    expect(result.lines[0].kind).toBe('number')
  })

  it('dates render as MMM d yyyy', () => {
    const result = evaluateDocument(['date("2025-01-08")'])
    expect(result.lines[0].display).toBe('Jan 8 2025')
    expect(result.lines[0].kind).toBe('date')
  })

  it('diffDays durations show integer days with a days unit', () => {
    const result = evaluateDocument(['diffDays(date("2026-09-06"), date("2026-12-01"))'])
    expect(Math.round(result.lines[0].value ?? Number.NaN)).toBe(86)
    expect(result.lines[0].display).toBe('86')
    expect(result.lines[0].unit).toBe('days')
    expect(result.lines[0].kind).toBe('duration')
  })

  it('transfer durations keep the composite display with no unit split', () => {
    const result = evaluateDocument(['500 GB at 100 Mbps'])
    expect(result.lines[0].value).toBeCloseTo(40000)
    // One composite format for every computed time (ADR-20260930-025)
    expect(result.lines[0].display).toBe('11 h 6 min 40 s')
    expect(result.lines[0].unit).toBeUndefined()
    expect(result.lines[0].kind).toBe('duration')
  })

  it('plain arithmetic keeps the locale number format', () => {
    const result = evaluateDocument(['1000 * 2.5'])
    expect(result.lines[0].display).toBe('2,500')
    expect(result.lines[0].unit).toBeUndefined()
  })
})

describe('abbreviateError', () => {
  it('maps undefined-variable errors to undef <name>', () => {
    expect(abbreviateError('undefined variable: fuel_rate')).toBe('undef fuel_rate')
    expect(abbreviateError('undefined variable b')).toBe('undef b')
    expect(abbreviateError('Unknown symbol: x')).toBe('undef x')
  })

  it('maps unknown-unit errors to unit <tok>', () => {
    expect(abbreviateError('Unknown unit zorps or meters')).toBe('unit zorps')
  })

  it('truncates generic errors to three tokens with an ellipsis', () => {
    expect(abbreviateError('parse error [1:5]: Expected EOF')).toBe('parse error [1:5]: …')
  })

  it('caps over-long errors at ~24 characters', () => {
    const short = abbreviateError('aaaaaaaa bbbbbbbb cccccccc dddd')
    expect(short.length).toBeLessThanOrEqual(24)
    expect(short.endsWith('…')).toBe(true)
  })

  it('the engine surfaces errorShort alongside the full error', () => {
    const result = evaluateDocument(['fuel_rate'])
    expect(result.lines[0].error).toBe('undefined variable: fuel_rate')
    expect(result.lines[0].errorShort).toBe('undef fuel_rate')
  })
})

describe('converted measurements (ADR-20260930-009)', () => {
  it.each([
    ['5 kg to lb', '11.02', 'lb', 11.02, 11.0231131],
    ['10 km to miles', '6.21', 'mi', 6.21, 6.2137],
    ['1 mm to in', '0.0394', 'in', 0.0394, 0.0393701],
    ['48 in to cm', '121.92', 'cm', 121.92, 121.92],
    // a clock time's magnitude is seconds, so it totals with other times (ADR-20260930-023)
    ['1 week to days', '7', 'days', 604_800, 7],
  ])('%s shows %s %s', (line, display, unit, magnitude, value) => {
    const [result] = evaluateDocument([line]).lines
    expect(result.display).toBe(display)
    expect(result.unit).toBe(unit)
    // Totals add what the row shows; later lines still use the exact value.
    expect(result.magnitude).toBe(magnitude)
    expect(result.value).toBeCloseTo(value, 4)
  })

  it('a year has no fixed number of days, so 1 year to days is refused (ADR-20260930-020)', () => {
    const [result] = evaluateDocument(['1 year to days']).lines
    expect(result.error).toBe('Calendar units: year and day')
    expect(result.display).toBeUndefined()
  })

  it('a typed measurement keeps the precision it was typed with', () => {
    const [result] = evaluateDocument(['1.125 in']).lines
    expect(result.display).toBe('1.125')
  })
})

describe('tiny converted measurements (QA 2026-09-30)', () => {
  it('a result below 1 shows its 3 significant digits, the same number the total adds', () => {
    const [mg] = evaluateDocument(['0.1 mg to kg']).lines
    expect(mg.display).toBe('0.0000001')
    expect(mg.magnitude).toBe(1e-7)
    const [mm] = evaluateDocument(['0.001 mm to in']).lines
    expect(mm.display).toBe('0.0000394')
    expect(mm.magnitude).toBe(0.0000394)
  })
})
