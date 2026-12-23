import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { evaluateDocument, formatNumber } from '../../src/modules/engine/evaluate'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { LISBON_CONTENT } from './fixtures/sheets'

describe('evaluateDocument', () => {
  it('evaluates assignments and references', () => {
    const lines = ['a = 10', 'b = a * 2', 'b + 5']
    const result = evaluateDocument(lines)
    const aLine = result.lines.find((line) => line.line === 1)
    const bLine = result.lines.find((line) => line.line === 2)
    const cLine = result.lines.find((line) => line.line === 3)
    expect(aLine?.value).toBe(10)
    expect(bLine?.value).toBe(20)
    expect(cLine?.value).toBe(25)
    expect(result.runningTotal).toBe(55)
  })

  it('supports SI suffixes and currency symbols', () => {
    const lines = ['revenue = $12.5k', 'costs = 2.5k', 'revenue - costs']
    const result = evaluateDocument(lines)
    const revenue = result.lines.find((line) => line.line === 1)
    const costs = result.lines.find((line) => line.line === 2)
    const net = result.lines.find((line) => line.line === 3)
    expect(revenue?.value).toBeCloseTo(12_500)
    expect(costs?.value).toBeCloseTo(2_500)
    expect(net?.value).toBeCloseTo(10_000)
  })

  it('handles units with normalization', () => {
    const lines = ['run = 5km', 'walk = 500m', 'total = run + walk']
    const result = evaluateDocument(lines)
    const run = result.lines.find((line) => line.line === 1)
    const walk = result.lines.find((line) => line.line === 2)
    const total = result.lines.find((line) => line.line === 3)
    // Amounts stay in their own unit; a sum takes the larger one (ADR-20260930-018)
    expect(run?.value).toBe(5)
    expect(run?.unit).toBe('km')
    expect(walk?.value).toBe(500)
    expect(walk?.unit).toBe('m')
    expect(total?.value).toBe(5.5)
    expect(total?.unit).toBe('km')
  })

  it('supports basic date arithmetic and timezone conversion', () => {
    const lines = ['start = date("2025-01-01")', 'end = addDays(start, 7)', 'diffDays(start, end)', 'tz(end, "UTC")']
    const result = evaluateDocument(lines)
    const diff = result.lines.find((line) => line.line === 3)
    const endTz = result.lines.find((line) => line.line === 4)
    expect(diff?.value).toBeCloseTo(7)
    expect(endTz?.display).toContain('Jan 8 2025')
  })

  describe('edge cases', () => {
    it('handles forward references correctly', () => {
      const lines = ['b', 'b = 10']
      const result = evaluateDocument(lines)
      const first = result.lines.find((line) => line.line === 1)
      const second = result.lines.find((line) => line.line === 2)
      expect(first?.value).toBe(10)
      expect(second?.value).toBe(10)
    })

    it('handles empty document', () => {
      const result = evaluateDocument([])
      expect(result.lines).toHaveLength(0)
      expect(result.runningTotal).toBe(0)
    })

    it('handles single line document', () => {
      const result = evaluateDocument(['42'])
      expect(result.lines).toHaveLength(1)
      expect(result.lines[0].value).toBe(42)
      expect(result.runningTotal).toBe(42)
    })

    it('handles circular reference detection via iteration limit', () => {
      const lines = ['a = b + 1', 'b = a + 1']
      const result = evaluateDocument(lines)
      // Should fail to evaluate due to circular dependency
      // Either produces errors or values remain undefined
      const hasError = result.lines[0].error || result.lines[1].error
      const hasUndefined = result.lines[0].value === undefined || result.lines[1].value === undefined
      expect(hasError || hasUndefined).toBeTruthy()
    })

    it('handles maximum iteration limit for complex dependencies', () => {
      // Create a long chain of dependencies
      const lines = Array.from({ length: 100 }, (_, i) =>
        i === 0 ? 'a0 = 1' : `a${i} = a${i-1} + 1`
      )
      const result = evaluateDocument(lines)
      // Should eventually resolve or hit iteration limit
      const lastLine = result.lines[99]
      expect(lastLine.value !== undefined || lastLine.error !== undefined).toBe(true)
    })
  })

  describe('line type detection', () => {
    it('identifies empty lines', () => {
      const result = evaluateDocument(['', '  ', '\t'])
      result.lines.forEach((line) => {
        expect(line.type).toBe('empty')
      })
    })

    it('identifies comments', () => {
      const result = evaluateDocument(['// This is a comment', '  // Another comment'])
      result.lines.forEach((line) => {
        expect(line.type).toBe('comment')
      })
    })

    it('identifies headings', () => {
      const result = evaluateDocument(['# Main Heading', '## Subheading', '### Third Level'])
      result.lines.forEach((line) => {
        expect(line.type).toBe('heading')
      })
    })

    it('identifies labels', () => {
      const result = evaluateDocument(['Total:', 'Subtotal:', 'Result:'])
      result.lines.forEach((line) => {
        expect(line.type).toBe('label')
      })
    })

    it('identifies calc lines', () => {
      const result = evaluateDocument(['5 + 3', 'x = 10', '42'])
      result.lines.forEach((line) => {
        expect(line.type).toBe('calc')
      })
    })
  })

  describe('section handling', () => {
    it('calculates subtotals per section', () => {
      const lines = [
        '# Income',
        '1000',
        '500',
        '# Expenses',
        '200',
        '100',
      ]
      const result = evaluateDocument(lines)
      expect(result.sections['Income']).toBe(1500)
      expect(result.sections['Expenses']).toBe(300)
      expect(result.runningTotal).toBe(1800)
    })

    it('handles sections without values', () => {
      const lines = ['# Empty Section', '# Another Section', '100']
      const result = evaluateDocument(lines)
      expect(result.sections['Empty Section']).toBe(0)
      expect(result.sections['Another Section']).toBe(100)
    })

    it('attaches section subtotals to heading lines', () => {
      const lines = ['# Income', '1000', '500', '## Sub', '10']
      const result = evaluateDocument(lines)
      const income = result.lines.find((line) => line.line === 1)
      const sub = result.lines.find((line) => line.line === 4)
      expect(income?.type).toBe('heading')
      expect(income?.subtotal).toBe(1500)
      expect(sub?.type).toBe('heading')
      expect(sub?.subtotal).toBe(10)
    })
  })

  describe('kind tagging and totals', () => {
    it('excludes date lines from running total', () => {
      const lines = ['date("2025-01-01")', '100', '200']
      const result = evaluateDocument(lines)
      expect(result.lines[0].kind).toBe('date')
      expect(result.lines[1].kind).toBe('number')
      expect(result.runningTotal).toBe(300)
    })

    it('excludes date lines from section subtotals', () => {
      const lines = ['# Section', 'date("2025-01-01")', '50']
      const result = evaluateDocument(lines)
      expect(result.sections['Section']).toBe(50)
    })

    it('still totals durations', () => {
      const lines = ['diffDays(date("2025-01-01"), date("2025-01-08"))', '100']
      const result = evaluateDocument(lines)
      expect(result.lines[0].kind).toBe('duration')
      expect(result.runningTotal).toBeCloseTo(107)
    })
  })

  describe('SI suffix handling', () => {
    it('expands k suffix to thousands', () => {
      const lines = ['5k', '2.5k']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(5000)
      expect(result.lines[1].value).toBe(2500)
    })

    it('expands M suffix to millions', () => {
      const lines = ['1.5M', '10M']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(1_500_000)
      expect(result.lines[1].value).toBe(10_000_000)
    })

    it('expands G suffix to billions', () => {
      const lines = ['2G', '0.5G']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(2_000_000_000)
      expect(result.lines[1].value).toBe(500_000_000)
    })
  })

  describe('currency handling', () => {
    // Symbol amounts convert like currency words, so their value is USD.
    // Pinned: 0.5 EUR and 0.8 GBP per USD.
    const saved = { ...currencyRates }
    beforeEach(() => {
      Object.assign(currencyRates, { EUR: 0.5, GBP: 0.8 })
    })
    afterEach(() => {
      Object.assign(currencyRates, saved)
    })

    it('strips $ symbol', () => {
      const lines = ['$100', '$1,234.56']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(100)
      expect(result.lines[1].value).toBeCloseTo(1234.56)
    })

    it('€ amounts are EUR: €100 is 200 USD, the same as 100 EUR', () => {
      const lines = ['€100', '€1,234.56', '100 EUR', '50€']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(200, 6)
      expect(result.lines[0].display).toBe('100.00')
      expect(result.lines[0].unit).toBe('EUR')
      expect(result.lines[1].value).toBeCloseTo(2469.12, 6)
      expect(result.lines[1].display).toBe('1,234.56')
      expect(result.lines[2].value).toBeCloseTo(200, 6)
      expect(result.lines[3].value).toBeCloseTo(100, 6)
      expect(result.lines[3].unit).toBe('EUR')
    })

    it('£ amounts are GBP: £100 is 125 USD', () => {
      const lines = ['£100', '£1,234.56']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(125, 6)
      expect(result.lines[0].display).toBe('100.00')
      expect(result.lines[0].unit).toBe('GBP')
      expect(result.lines[1].value).toBeCloseTo(1543.2, 6)
    })

    it('mixed symbols add as real amounts and show USD: €50 + $10 is 110 USD', () => {
      const [line] = evaluateDocument(['€50 + $10']).lines
      expect(line.value).toBeCloseTo(110, 6)
      expect(line.display).toBe('110.00')
      expect(line.unit).toBe('USD')
    })
  })

  describe('thousand separators', () => {
    it('removes thousand separators from numbers', () => {
      const lines = ['1,000', '1,234,567', '10,000.50']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(1000)
      expect(result.lines[1].value).toBe(1_234_567)
      expect(result.lines[2].value).toBeCloseTo(10000.5)
    })
  })

  describe('percentage conversion', () => {
    it('converts percentage to decimal', () => {
      const lines = ['50%', '25%', '100 * 10%']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(0.5)
      expect(result.lines[1].value).toBeCloseTo(0.25)
      expect(result.lines[2].value).toBeCloseTo(10)
    })
  })

  describe('unit conversion expressions', () => {
    it('converts km to m', () => {
      const lines = ['5km to m', '10 km in m']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(5000)
      expect(result.lines[1].value).toBeCloseTo(10000)
    })

    it('converts lb to kg', () => {
      const lines = ['10lb to kg', '220 lbs in kg']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(4.535924, 3)
      expect(result.lines[1].value).toBeCloseTo(99.790374, 3)
    })

    it('handles temperature normalization', () => {
      // A reading stays in its own scale (ADR-20260930-021); glued K is still
      // the SI thousands suffix
      const lines = ['100C', '212F']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(100)
      expect(result.lines[0].unit).toBe('°C')
      expect(result.lines[1].value).toBe(212)
      expect(result.lines[1].unit).toBe('°F')
    })
  })
})

describe('formatNumber', () => {
  it('formats with default en-US locale', () => {
    expect(formatNumber(1234.56, 'en-US')).toBe('1,234.56')
    expect(formatNumber(1000000, 'en-US')).toBe('1,000,000')
  })

  it('formats with European locale (de-DE)', () => {
    const formatted = formatNumber(1234.56, 'de-DE')
    // German locale uses . for thousands and , for decimals
    expect(formatted).toBe('1.234,56')
  })

  it('respects maximum fraction digits', () => {
    const value = 1234.123456789
    const formatted = formatNumber(value, 'en-US')
    // Default maximumFractionDigits is 6
    expect(formatted).toBe('1,234.123457')
  })

  it('handles whole numbers', () => {
    expect(formatNumber(1000, 'en-US')).toBe('1,000')
    expect(formatNumber(42, 'en-US')).toBe('42')
  })

  it('handles very small numbers', () => {
    expect(formatNumber(0.000001, 'en-US')).toBe('0.000001')
    // ADR-20260930-014: a small non-zero value never reads 0
    expect(formatNumber(0.0000001, 'en-US')).toBe('0.0000001')
  })
})

describe('magnitude (E1: the number display shows, in unit)', () => {
  it('magnitude is the typed number on a bare-unit line (48 in -> 48, value 48)', () => {
    const [inches, dollars, converted, days, plain] = evaluateDocument([
      '48 in',
      '$20',
      '48 in to cm',
      'diffDays(date("2026-01-01"), date("2026-01-11"))',
      '2 + 3',
    ]).lines
    expect(inches.magnitude).toBe(48)
    expect(inches.value).toBe(48)
    expect(inches.unit).toBe('in')
    expect(dollars.magnitude).toBe(20)
    expect(converted.magnitude).toBeCloseTo(121.92, 6)
    // Clock times total together in seconds (ADR-20260930-023)
    expect(days.magnitude).toBe(864_000)
    expect(days.unitKey).toBe('time')
    expect(plain.magnitude).toBe(5)
  })

  it('a fiat line magnitude is the amount rounded to the cents it shows; value keeps full precision', () => {
    const [third, negative, tie] = evaluateDocument(['$10 / 3', '-$10 / 3', '$0.125']).lines
    expect(third.display).toBe('3.33')
    expect(third.magnitude).toBe(3.33)
    expect(third.value).toBeCloseTo(3.333333, 6)
    expect(negative.display).toBe('-3.33')
    expect(negative.magnitude).toBe(-3.33)
    expect(tie.display).toBe('0.13')
    expect(tie.magnitude).toBe(0.13)
  })

  it('a crypto line has no fixed decimals, so its magnitude is not rounded', () => {
    const [coin] = evaluateDocument(['1 BTC / 3']).lines
    expect(coin.unit).toBe('BTC')
    expect(coin.magnitude).toBeCloseTo(0.333333333, 9)
  })

  it('dates carry no magnitude; transfer durations are times that total in seconds', () => {
    const [date, transfer, failed] = evaluateDocument([
      'date("2026-12-25")',
      '500 GB at 100 Mbps',
      'nope + 1',
    ]).lines
    expect(date.kind).toBe('date')
    expect(date.display).toBe('Dec 25 2026')
    expect('magnitude' in date).toBe(false)
    expect(transfer.kind).toBe('duration')
    expect(transfer.display).toBe('11 h 6 min 40 s')
    expect(transfer.magnitude).toBe(40_000)
    expect(transfer.unitKey).toBe('time')
    expect('magnitude' in failed).toBe(false)
  })
})

// Currency-word lines (`138 EUR`, `0.5 BTC`). Stored rates are mixed: fiat is
// units per USD (EUR 0.5 = 0.5 EUR buys 1 USD), crypto is USD per coin.
// Rates are pinned per test; every expectation below is a hand-computed literal.
describe('currency words', () => {
  const saved = { ...currencyRates }

  beforeEach(() => {
    Object.assign(currencyRates, { USD: 1, EUR: 0.5, GBP: 0.8, JPY: 157, BTC: 60_000 })
  })

  afterEach(() => {
    Object.assign(currencyRates, saved)
  })

  describe('fiat direction (value is USD)', () => {
    it('138 EUR at 0.5 EUR per USD is worth 276 USD', () => {
      const [line] = evaluateDocument(['138 EUR']).lines
      expect(line.value).toBeCloseTo(276, 6)
    })

    it('314 JPY at 157 JPY per USD is worth 2 USD', () => {
      const [line] = evaluateDocument(['314 JPY']).lines
      expect(line.value).toBeCloseTo(2, 6)
    })

    it('controls: crypto (USD per coin) and USD itself are unaffected', () => {
      const [btc, usd] = evaluateDocument(['0.5 BTC', '10 USD']).lines
      expect(btc.value).toBeCloseTo(30_000, 6)
      expect(usd.value).toBeCloseTo(10, 6)
    })
  })

  describe('a currency amount keeps its currency', () => {
    it('rate = 138 EUR displays 138.00 EUR', () => {
      const [rate] = evaluateDocument(['rate = 138 EUR']).lines
      expect(rate.display).toBe('138.00')
      expect(rate.unit).toBe('EUR')
    })

    it('stay = rate × 6 carries EUR through the variable', () => {
      const [, stay] = evaluateDocument(['rate = 138 EUR', 'stay = rate × 6']).lines
      expect(stay.display).toBe('828.00')
      expect(stay.unit).toBe('EUR')
    })
  })

  describe('X in USD converts', () => {
    it('stay in USD converts the EUR variable to 1,656.00 USD', () => {
      const [, , inUsd] = evaluateDocument([
        'rate = 138 EUR',
        'stay = rate × 6',
        'stay in USD',
      ]).lines
      expect(inUsd.error).toBeUndefined()
      expect(inUsd.value).toBeCloseTo(1656, 6)
      expect(inUsd.display).toBe('1,656.00')
      expect(inUsd.unit).toBe('USD')
    })

    it.each(['138 EUR in USD', '138 EUR to USD', '138 eur in usd', '138 EUR in $'])(
      '%s is 276.00 USD',
      (line) => {
        const [result] = evaluateDocument([line]).lines
        expect(result.error).toBeUndefined()
        expect(result.value).toBeCloseTo(276, 6)
        expect(result.display).toBe('276.00')
        expect(result.unit).toBe('USD')
      },
    )

    it('100 USD in JPY is 15,700.00 JPY', () => {
      const [line] = evaluateDocument(['100 USD in JPY']).lines
      expect(line.value).toBeCloseTo(100, 6)
      expect(line.display).toBe('15,700.00')
      expect(line.unit).toBe('JPY')
      expect(line.magnitude).toBeCloseTo(15_700, 6)
    })

    it('a bare number is taken to be in the target: 5 in EUR is 5.00 EUR (10 USD)', () => {
      const [line] = evaluateDocument(['5 in EUR']).lines
      expect(line.value).toBeCloseTo(10, 6)
      expect(line.display).toBe('5.00')
      expect(line.unit).toBe('EUR')
    })

    it('a converted variable carries its new currency', () => {
      const [, usd, doubled] = evaluateDocument(['rate = 138 EUR', 'usd = rate in USD', 'usd × 2']).lines
      expect(usd.display).toBe('276.00')
      expect(usd.unit).toBe('USD')
      expect(doubled.display).toBe('552.00')
      expect(doubled.unit).toBe('USD')
    })

    it('`in` before a length unit is still inches', () => {
      const [inches, converted] = evaluateDocument(['48 in', '48 in to cm']).lines
      expect(inches.display).toBe('48')
      expect(inches.unit).toBe('in')
      expect(converted.display).toBe('121.92')
      expect(converted.unit).toBe('cm')
    })
  })

  describe('which currency a line shows', () => {
    it('lineN references carry the currency', () => {
      const [, doubled] = evaluateDocument(['138 EUR', 'line1 × 2']).lines
      expect(doubled.display).toBe('276.00')
      expect(doubled.unit).toBe('EUR')
    })

    it('mixing currencies shows USD: 138 EUR + 314 JPY is 278.00 USD', () => {
      const [line] = evaluateDocument(['138 EUR + 314 JPY']).lines
      expect(line.value).toBeCloseTo(278, 6)
      expect(line.display).toBe('278.00')
      expect(line.unit).toBe('USD')
    })

    it('a plain variable stays a plain number', () => {
      const [, , line] = evaluateDocument(['nights = 6', 'extra = 2', 'nights + extra']).lines
      expect(line.display).toBe('8')
      expect(line.unit).toBeUndefined()
    })

    it('a sheet variable named like a coin is the variable, not the rate', () => {
      const [, doubled] = evaluateDocument(['sol = 5', 'sol × 2']).lines
      expect(doubled.value).toBe(10)
      expect(doubled.display).toBe('10')
      expect(doubled.unit).toBeUndefined()
    })

    it('the Lisbon trip sheet shows what the Focus artboard shows', () => {
      const lines = evaluateDocument(LISBON_CONTENT.split('\n')).lines
      const shown = lines
        .filter((line) => line.type === 'calc')
        .map((line) => `${line.raw} -> ${line.display} ${line.unit ?? ''}`.trim())
      expect(shown).toEqual([
        'nights = 6 -> 6',
        'travelers = 2 -> 2',
        'rate = 138 EUR -> 138.00 EUR',
        'stay = rate × nights -> 828.00 EUR',
        'stay in USD -> 1,656.00 USD',
        'flights = travelers × $412 -> 824.00 USD',
        'shared = $640 -> 640.00 USD',
      ])
    })
  })

  describe('a one-currency line is worked out in that currency', () => {
    it.each([
      ['€100 - 10', '90.00', 180],
      ['€100 - 10%', '90.00', 180],
      ['5 EUR + 3', '8.00', 16],
      ['round(10.555 EUR)', '11.00', 22],
    ])('%s is %s EUR', (line, display, usd) => {
      const [result] = evaluateDocument([line]).lines
      expect(result.display).toBe(display)
      expect(result.unit).toBe('EUR')
      expect(result.value).toBeCloseTo(usd, 6)
    })

    it('10 EUR then line1 / 2 + 1 is 6.00 EUR', () => {
      const [, line] = evaluateDocument(['10 EUR', 'line1 / 2 + 1']).lines
      expect(line.display).toBe('6.00')
      expect(line.unit).toBe('EUR')
    })

    it('the ratio of two EUR amounts is 2, not 2 converted', () => {
      const [, , ratio] = evaluateDocument(['a = 10 EUR', 'b = 5 EUR', 'a / b']).lines
      expect(ratio.magnitude).toBeCloseTo(2, 6)
    })
  })

  describe('how amounts are written', () => {
    it.each([
      ['100EUR', '100.00', 'EUR', 200],
      ['5eur', '5.00', 'EUR', 10],
      ['x = 20GBP', '20.00', 'GBP', 25],
      ['0.5BTC', '0.5', 'BTC', 30_000],
      ['12.5k EUR', '12,500.00', 'EUR', 25_000],
      ['€-5', '-5.00', 'EUR', -10],
      ['$-5', '-5.00', 'USD', -5],
      ['€\u22125', '-5.00', 'EUR', -10], // U+2212, the minus sign the editor shows
      ['-€5', '-5.00', 'EUR', -10],
      ['5k€', '5,000.00', 'EUR', 10_000],
    ])('%s shows %s %s', (line, display, unit, usd) => {
      const [result] = evaluateDocument([line]).lines
      expect(result.error).toBeUndefined()
      expect(result.display).toBe(display)
      expect(result.unit).toBe(unit)
      expect(result.value).toBeCloseTo(usd, 6)
    })

    it('100EUR in JPY is 31,400.00 JPY', () => {
      const [line] = evaluateDocument(['100EUR in JPY']).lines
      expect(line.display).toBe('31,400.00')
      expect(line.unit).toBe('JPY')
    })

    it('a name that merely contains a currency word is not a currency', () => {
      const [, line] = evaluateDocument(['myusd = 3', 'myusd × 2']).lines
      expect(line.display).toBe('6')
      expect(line.unit).toBeUndefined()
    })
  })

  describe('what cannot convert', () => {
    it.each(['5 kg in EUR', '5 in to EUR'])('%s is an incompatible-units error', (line) => {
      const [result] = evaluateDocument([line]).lines
      expect(result.error).toMatch(/incompatible units/i)
      expect(result.display).toBeUndefined()
    })

    it('a missing rate is named, not shown as Infinity', () => {
      currencyRates.EUR = 0
      const [amount, converted] = evaluateDocument(['100 EUR', '5 in EUR']).lines
      expect(amount.error).toBe('No exchange rate for EUR')
      expect(converted.error).toBe('No exchange rate for EUR')
    })
  })
})

describe('percent steps (ADR-20260930-008)', () => {
  const at = (lines: string[], index = lines.length - 1) => evaluateDocument(lines).lines[index]

  it.each([
    ['100 + 20%', 120],
    ['100 - 20%', 80],
    ['100 − 20%', 80],
    ['50 + 50 + 20%', 120],
    ['200 - 50 + 10%', 165],
    ['100 + 20% - 10%', 108],
    ['100 + 20% + 5', 125],
    ['2 × 50 + 20%', 120],
    ['(100 + 10%) × 2', 220],
    ['max(5, 100 + 20%)', 120],
    ['1,000 + 5%', 1050],
    ['5km + 10%', 5.5],
    // A percent that is not the whole right-hand term is plain arithmetic.
    ['100 + 20% × 2', 100.4],
    ['100 × 10%', 10],
    ['290k × 25%', 72_500],
    // A sign after an operator is unary: minus five percent, not a step.
    ['200 × -5%', -10],
    // Percents summed inside brackets stay a sum: 100 × 25%, not 100 × 21%.
    ['100 × (20% + 5%)', 25],
  ])('%s is %d', (line, expected) => {
    const result = at([line])
    expect(result.error).toBeUndefined()
    expect(result.kind).toBe('number')
    expect(result.value).toBeCloseTo(expected, 9)
  })

  it('a percent variable or lineN adds a percent too', () => {
    expect(at(['vat = 20%', '100 + vat']).value).toBeCloseTo(120, 9)
    expect(at(['vat = 20%', 'price = 250', 'price - vat']).value).toBeCloseTo(200, 9)
    expect(at(['15%', '200 + line1']).value).toBeCloseTo(230, 9)
    // Defined after the line that uses it
    expect(at(['100 + vat', 'vat = 20%'], 0).value).toBeCloseTo(120, 9)
    // A name that holds a plain number is still added as a number
    expect(at(['fee = 0.2', '100 + fee']).value).toBeCloseTo(100.2, 9)
  })

  it('a percent line shows as a percent and stays out of every total', () => {
    const result = evaluateDocument(['## Costs', 'vat = 20%', 'net = 100', 'net + vat'])
    const vat = result.lines[1]
    expect(vat.kind).toBe('percent')
    expect(vat.value).toBeCloseTo(0.2, 9)
    expect(vat.display).toBe('20')
    expect(vat.unit).toBe('%')
    expect(vat.magnitude).toBeUndefined()
    expect(result.lines[3].display).toBe('120')
    expect(result.runningTotal).toBeCloseTo(220, 9)
    expect(result.lines[0].subtotal).toBeCloseTo(220, 9)
  })

  it('percents added to percents stay a percent', () => {
    expect(at(['20% + 5%']).display).toBe('25')
    expect(at(['20% + 5%']).unit).toBe('%')
    expect(at(['vat = 20%', 'vat - 5%']).display).toBe('15')
    expect(at(['-5%']).display).toBe('-5')
    expect(at(['(7.5%)']).display).toBe('7.5')
  })

  it('a percent step on a currency keeps the currency', () => {
    const saved = { ...currencyRates }
    Object.assign(currencyRates, { EUR: 0.5 })
    try {
      const euro = at(['€100 + 20%'])
      expect(euro.display).toBe('120.00')
      expect(euro.unit).toBe('EUR')
      const dollars = at(['$200 - 15%'])
      expect(dollars.display).toBe('170.00')
      expect(dollars.unit).toBe('USD')
    } finally {
      Object.assign(currencyRates, saved)
    }
  })
})

describe('percent of (ADR-20260930-010)', () => {
  const at = (lines: string[], index = lines.length - 1) => evaluateDocument(lines).lines[index]

  it.each([
    ['20% of 100', 20],
    ['15% of 80', 12],
    ['7.5% of 200', 15],
    ['20% OF 100', 20],
    ['20%of 100', 20],
    ['20% of 100 + 5', 25],
    ['10 + 20% of 100', 30],
    ['100 - 20% of 100', 80],
    ['100 − 20% of 100', 80],
    ['20% of (50 + 50)', 20],
    ['(5% + 15%) of 200', 40],
    ['round(33% of 10)', 3],
    ['20% of 5k', 1000],
    ['20% of 1,000', 200],
  ])('%s is %d', (line, expected) => {
    const result = at([line])
    expect(result.error).toBeUndefined()
    expect(result.kind).toBe('number')
    expect(result.value).toBeCloseTo(expected, 9)
  })

  it('a percent variable or lineN works with of', () => {
    expect(at(['vat = 20%', 'vat of 250']).value).toBeCloseTo(50, 9)
    expect(at(['vat = 20%', 'price = 250', 'vat of price']).value).toBeCloseTo(50, 9)
    expect(at(['15%', 'line1 of 200']).value).toBeCloseTo(30, 9)
    expect(at(['tip = 18% of 50', 'tip × 2']).value).toBeCloseTo(18, 9)
  })

  it('of after something that is not a percent is still an error', () => {
    expect(at(['3 of 4']).error).toBeDefined()
    expect(at(['(2 + 3) of 4']).error).toBeDefined()
    expect(at(['fee = 0.2', 'fee of 100']).error).toBeDefined()
  })

  it('a share of a currency keeps the currency and counts towards totals', () => {
    const saved = { ...currencyRates }
    Object.assign(currencyRates, { EUR: 0.5 })
    try {
      const dollars = at(['20% of $50'])
      expect(dollars.display).toBe('10.00')
      expect(dollars.unit).toBe('USD')
      expect(dollars.magnitude).toBe(10)
      const euros = at(['10% of 138 EUR'])
      expect(euros.display).toBe('13.80')
      expect(euros.unit).toBe('EUR')
    } finally {
      Object.assign(currencyRates, saved)
    }
  })
})

describe('percent off and on (ADR-20260930-010)', () => {
  const at = (lines: string[], index = lines.length - 1) => evaluateDocument(lines).lines[index]

  it.each([
    ['20% off 50', 40],
    ['20% on 50', 60],
    ['20% OFF 50', 40],
    ['20%off 50', 40],
    ['7% off 100', 93],
    ['20% off 50 + 10', 50],
    ['10 + 20% off 50', 50],
    ['20% off (50 + 10)', 48],
    ['(5% + 15%) off 200', 160],
    ['(5% + 15%) on 200', 240],
  ])('%s is %d', (line, expected) => {
    const result = at([line])
    expect(result.error).toBeUndefined()
    expect(result.kind).toBe('number')
    expect(result.value).toBeCloseTo(expected, 9)
  })

  it('shows no float noise: 7% off 100 is 93', () => {
    expect(at(['7% off 100']).display).toBe('93')
  })

  it('works with percent variables, lineN and currencies', () => {
    expect(at(['vat = 20%', 'vat on 250']).value).toBeCloseTo(300, 9)
    expect(at(['25%', 'line1 off 80']).value).toBeCloseTo(60, 9)
    const saved = { ...currencyRates }
    Object.assign(currencyRates, { EUR: 0.5 })
    try {
      const sale = at(['discount = 25%', 'discount off $80'])
      expect(sale.display).toBe('60.00')
      expect(sale.unit).toBe('USD')
      const markup = at(['15% on 138 EUR'])
      expect(markup.display).toBe('158.70')
      expect(markup.unit).toBe('EUR')
    } finally {
      Object.assign(currencyRates, saved)
    }
  })

  it('off or on after something that is not a percent is still an error', () => {
    expect(at(['3 off 4']).error).toBeDefined()
    expect(at(['(2 + 3) on 4']).error).toBeDefined()
  })
})

describe('a percent is a value the parser knows (QA 2026-09-30)', () => {
  const at = (lines: string[], index = lines.length - 1) => evaluateDocument(lines).lines[index]

  it.each([
    // R1: a percent step inside a conditional applies to its own branch only
    ['1 ? 50 : 100 + 10%', 50],
    ['0 ? 50 : 100 + 10%', 110],
    ['1 ? 100 + 10% : 50', 110],
    // R2: a comparison sees the stepped amount
    ['5 > 100 + 10%', 0],
    ['200 > 100 + 10%', 1],
    // G1: a bracketed percent is still a percent
    ['100 + (20%)', 120],
    ['100 + (10% + 10%)', 120],
    // G2: a negative percent
    ['100 + -20%', 80],
    ['100 - -20%', 120],
    ['100 + (-20%)', 80],
    // G3: a percent first, then the amount
    ['20% + 100', 120],
    ['20% + 5% + 100', 125],
    // .5% is half a percent
    ['100 + .5%', 100.5],
  ])('%s is %d', (line, expected) => {
    const result = at([line])
    expect(result.error).toBeUndefined()
    expect(result.value).toBeCloseTo(expected, 9)
  })

  it('a percent variable works the same in every position', () => {
    expect(at(['vat = 20%', 'a = 50', 'a > 10 ? a : a + vat']).value).toBeCloseTo(50, 9)
    expect(at(['vat = 20%', 'vat + 100']).value).toBeCloseTo(120, 9)
    expect(at(['vat = 20%', '100 + (vat)']).value).toBeCloseTo(120, 9)
    expect(at(['neg = -20%', '100 + neg']).value).toBeCloseTo(80, 9)
    expect(at(['vat = 20%', 'same = vat == 20% ? 1 : 0']).value).toBe(1)
  })

  it('G4: seventy 1% steps compound, none dropped', () => {
    const line = `100${' + 1%'.repeat(70)}`
    // 100 × 1.01^70, worked out separately to 40 digits
    expect(at([line]).value).toBeCloseTo(200.6763368395, 6)
  })

  it('percents of percents stay percents', () => {
    expect(at(['50% × 50%']).display).toBe('25')
    expect(at(['50% × 50%']).unit).toBe('%')
    expect(at(['20% of 50%']).display).toBe('10')
    expect(at(['20% of 50%']).unit).toBe('%')
  })

  it('taking an amount from a percent is refused, not guessed', () => {
    expect(at(['20% - 100']).error).toMatch(/percent arithmetic/i)
    expect(at(['vat = 20%', 'vat - 100']).error).toMatch(/percent arithmetic/i)
  })

  it('10%3 is an error, not 0.13', () => {
    expect(at(['10%3']).error).toBeDefined()
    // A spaced % between numbers is still the remainder
    expect(at(['10 % 3']).value).toBe(1)
  })
})
