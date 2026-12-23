import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import type { LineResult } from '../../src/modules/engine/types'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { deriveSummary, formatTotal, summaryCaption } from '../../src/lib/summary'
import { copyTextForResult } from '../../src/lib/rowValue'
import { insertText } from '../../src/lib/editPipeline'

/**
 * Unit-aware math (docs/plans/UNIT_MATH_DESIGN.md §6, decisions in §12).
 * Every expectation is a literal: nothing is computed from a factor in the
 * unit table. A row reads `display unit`, or `!error` for a refusal.
 * Lines of a sheet are separated by `\n`; the last line is the one checked.
 */

const DEFAULT_RATES = { ...currencyRates, USD: 1, EUR: 0.92, GBP: 0.79, JPY: 157, BTC: 90_000 }
const saved = { ...currencyRates }
beforeEach(() => {
  Object.assign(currencyRates, DEFAULT_RATES)
})
afterEach(() => {
  Object.assign(currencyRates, saved)
})

function lastLine(text: string): LineResult {
  const lines = evaluateDocument(text.split('\n')).lines
  return lines[lines.length - 1]
}

/** What a line shows: `display unit`, or `!error` */
function shown(line: LineResult): string {
  if (line.error) return `!${line.error}`
  return [line.display, line.unit].filter((part) => part !== undefined && part !== '').join(' ')
}

const outcome = (text: string) => shown(lastLine(text))

type Row = [id: string, sheet: string, expected: string]

function table(rows: Row[], count: number) {
  it('has every row', () => {
    expect(rows).toHaveLength(count)
  })
  it.each(rows)('%s', (_id, sheet, expected) => {
    expect(outcome(sheet)).toBe(expected)
  })
}

describe('§6.1 basic arithmetic', () => {
  table(
    [
      ['A1', 'board = 48 in', '48 in'],
      ['A2', 'board = 48 in\nboard * 2', '96 in'],
      ['A3', 'board = 48 in\nboard + 1', '49 in'],
      ['A4', 'board = 48 in\nline1 * 2', '96 in'],
      ['A5', '5km + 500m', '5.5 km'],
      ['A6', '5 km + 500 m', '5.5 km'],
      ['A7', '500g + 1kg', '1.5 kg'],
      ['A8', '1h + 30min', '1 h 30 min'],
      ['A9', '2h * 3', '6 h'],
      ['A10', '12in * 2', '24 in'],
      ['A11', '10km / 2h', '5 km/h'],
      ['A12', '10 km / 30 min', '0.333 km/min'],
      ['A13', '100 km / h', '100 km/h'],
      // ADR-009 addendum: 2.9144 is exact to 4 decimals, so it is shown exactly (design said 2.91)
      ['A14', 'a = 2 m\nb = 3 ft\na + b', '2.9144 m'],
      ['A15', '3m', '3 m'],
      ['A16', '5g', '5 g'],
      ['A17', '5m + 1', '6 m'],
      ['A18', '5 ft + 3 in', '5.25 ft'],
      ['A19', '5 feet 3 inches', '5.25 ft'],
      ['A20', '1 h 30 min', '1 h 30 min'],
      ['A21', '2 lb 3 oz', '2.1875 lb'],
      ['A22', '1 lb + 1 kg', '1.45 kg'],
      ['A23', '10lb\n2kg\nline1 + line2', '6.54 kg'],
      ['A24', '5 kg + 3 m', '!Unit mismatch: kg + m'],
      ['A25', 'kg + m', '!Unit without a number: kg'],
      ['A26', '5 kg 3 m', '!Units side by side: kg m'],
      ['A27', '5 km + 500 m + 20', '!Needs a unit: 20 (km, m)'],
      ['A28', '10 km / 500 m', '20'],
      ['A29', '1 h / 30 min', '2'],
      ['A30', '3 m * 4 m', '12 m²'],
      ['A31', '3 m * 4 ft', '3.6576 m²'],
      ['A32', '(3 m)^2', '9 m²'],
      ['A33', '2 kW * 3 h', '6 kWh'],
      ['A34', '100 W * 1 day', '100 W·day'],
      ['A34b', '100 W * 1 day to kWh', '2.4 kWh'],
      ['A35', '500 GB / 10 MB/s', '13 h 53 min 20 s'],
      ['A36', '5 kg * 3 m', '!No unit for kg·m'],
      ['A37', '1 / 5 kg', '!Number divided by a unit: 1 / kg'],
      ['A38', '10 / 3 m', '!Number divided by a unit: 10 / m'],
      ['A39', '(10 / 3) m', '3.33 m'],
      ['A40', 'round(5.46 kg)', '5 kg'],
      ['A41', 'roundTo(5.456 kg, 1)', '5.5 kg'],
      ['A42', 'max(1 km, 500 m)', '1 km'],
      ['A43', 'max(5 kg, 3)', '5 kg'],
      ['A44', 'min(5 kg, 3 m)', '!Unit mismatch: kg vs m'],
      ['A45a', 'sqrt(9 kg)', '!Measurement in a function: sqrt'],
      ['A45b', 'log(5 km)', '!Measurement in a function: log'],
      ['A45c', 'hypot(3 m, 4 m)', '!Measurement in a function: hypot'],
      ['A46a', 'sin(90 deg)', '1'],
      ['A46b', 'sin(90°)', '1'],
      ['A47', '5 km > 500 m', '1'],
      ['A48a', '$10 / 0', "!Can't divide by zero"],
      ['A48b', '5 km / 0', "!Can't divide by zero"],
      ['A49y', 'w = 5 kg\nx = w * 2\nw = 3 lb\ny = w * 2', '6 lb'],
    ],
    54,
  )

  it('A14: magnitude is what the row shows, value stays exact', () => {
    const line = lastLine('a = 2 m\nb = 3 ft\na + b')
    expect(line.magnitude).toBe(2.9144)
    expect(line.value).toBe(2.9144)
  })

  it('A23: value 6.53592 kg', () => {
    expect(lastLine('10lb\n2kg\nline1 + line2').value).toBeCloseTo(6.53592, 5)
  })

  it('A49: names resolve per line, quantities included (ADR-013)', () => {
    const lines = evaluateDocument(['w = 5 kg', 'x = w * 2', 'w = 3 lb', 'y = w * 2']).lines
    expect(shown(lines[1])).toBe('10 kg')
    expect(shown(lines[3])).toBe('6 lb')
  })

  it('A50: a forward reference takes the first assignment below', () => {
    const lines = evaluateDocument(['total = a + b', 'a = 2 m', 'b = 3 ft']).lines
    expect(shown(lines[0])).toBe('2.9144 m')
  })
})

describe('§6.2 conversions', () => {
  table(
    [
      ['C1', 'w = 5 kg\nw to lb', '11.02 lb'],
      ['C2', 'board = 48 in\nboard to cm', '121.92 cm'],
      ['C3', '48 in to cm', '121.92 cm'],
      ['C4', '12 in in cm', '30.48 cm'],
      ['C5', '5 km to m / 1000', '!Conversion must end the line'],
      ['C6', '5 km / 1000 to m', '5 m'],
      ['C7', '(5 km to m) / 1000', '!Conversion must end the line'],
      ['C8', '1 + 1 km to m', '!Needs a unit: 1 (km, m)'],
      ['C9', '60 mph to km/h', '96.56 km/h'],
      ['C10', '1 m2 to sqft', '10.76 ft²'],
      ['C11', '100 sqft to m2', '9.29 m²'],
      ['C12', '10 ft / 2 min to km/h', '0.0914 km/h'],
      ['C13', '5 to cm', '!No unit to convert: 5 to cm'],
      ['C14', '5 in cm', '!No unit to convert: 5 to cm'],
      ['C15', '5 in to cm', '12.7 cm'],
      ['C16', '5 kg to cm', '!Incompatible units: kg to cm'],
      ['C17', '10 km to miles', '6.21 mi'],
      ['C18', '1 year to days', '!Calendar units: year and day'],
      ['C19', '3 days to h', '72 h'],
      ['C20', '30 mpg to L/100km', '7.84 L/100km'],
      ['C21', '8 L/100km to mpg', '29.4 mpg'],
      ['C22', '90 deg to rad', '1.57 rad'],
      ['C23', 'x = 5000 m\nx as km', '5 km'],
      ['C24', '1 year to months', '12 months'],
      ['C25', '1 week to days', '7 days'],
    ],
    25,
  )

  it('C3: value is the converted amount', () => {
    expect(lastLine('48 in to cm').value).toBe(121.92)
  })
})

describe('§6.3 temperature', () => {
  table(
    [
      ['T1', '100 F to C', '37.78 °C'],
      // lowercase c is cup or Celsius: refused (QA 2026-10-01); C stays Celsius
      ['T2', '37 c to f', '!Ambiguous unit: c (°C Celsius, cup cups)'],
      ['T2b', '37 C to f', '98.6 °F'],
      ['T3', '300 K to C', '26.85 °C'],
      ['T4a', '100 °F', '100 °F'],
      ['T4b', '100°F', '100 °F'],
      ['T4c', '100 degF', '100 °F'],
      ['T5', '-40 F to C', '-40 °C'],
      ['T6', '0 C to K', '273.15 K'],
      ['T7', '100F + 1', '101 °F'],
      ['T8', '100 °F + 1 to C', '38.33 °C'],
      ['T9', '32F + 32F', '!Temperature arithmetic: °F + °F'],
      ['T10', '70 °F - 60 °F', '!Temperature arithmetic: °F - °F'],
      ['T11a', '100 °F * 2', '!Temperature arithmetic: °F × number'],
      ['T11b', '100 °F / 2', '!Temperature arithmetic: °F / number'],
      ['T12a', '100 °F + 10%', '!Temperature arithmetic: °F + %'],
      ['T12b', '20% of 100 °F', '!Temperature arithmetic: °F × %'],
      ['T13', '100 °F + 1 °C', '!Temperature arithmetic: °F + °C'],
      ['T14', '100 °F > 37 °C', '1'],
      ['T15', 'round(98.64 °F)', '99 °F'],
      ['T16', 'abs(-40 °F)', '!Measurement in a function: abs'],
      ['T17', '300K', '300,000'],
      ['T18', '300 K', '300 K'],
    ],
    23,
  )
})

describe('§6.4 unit symbols and case (Q1, Q8)', () => {
  table(
    [
      ['U1', '1 mW to W', '0.001 W'],
      ['U2', '1 MW to W', '1,000,000 W'],
      ['U3', '1 mw to W', '!Ambiguous unit: mw (mW milliwatts, MW megawatts)'],
      ['U4', '8 Mb to MB', '1 MB'],
      ['U5', '5 Gb to GB', '0.625 GB'],
      ['U6', '1 Mb', '1 Mb'],
      ['U7', '5 gb', '5 GB'],
      ['U8', '1000kb to mb', '1 MB'],
      ['U9', '1 gb to Mb', '8,000 Mb'],
      ['U10', '100 mbps', '100 Mbps'],
      ['U11', '100 mbps to MB/s', '12.5 MB/s'],
      ['U12', '100 MBps to Mbps', '800 Mbps'],
      ['U13', '100 gb at 50 mbps', '4 h 26 min 40 s'],
      ['U14a', '100 MBPS', '!Ambiguous unit: MBPS (Mbps megabits/s, MB/s megabytes/s)'],
      ['U14b', '10 mb/s', '!Ambiguous unit: mb/s (MB/s megabytes/s, Mbps megabits/s)'],
      ['U15a', '3 M', '!Unknown unit M'],
      ['U15b', '10 M', '!Unknown unit M'],
      ['U16', '10M', '10,000,000'],
      ['U17', '5 KM', '5 km'],
      ['U18', '5 MM', '!Unknown unit MM'],
      ['U19a', '3 minutes', '3 min'],
      ['U19b', '2 hours', '2 h'],
      ['U19c', '1 hour', '1 h'],
      ['U19d', '5 mi', '5 mi'],
      ['U19e', '5 metres', '5 m'],
      ['U19f', '5 oz to grams', '141.75 g'],
      ['U19g', '90 min to hours', '1.5 h'],
      ['U19h', '1000 ms to s', '1 s'],
      ['U20', '2000 cal to kJ', '8,368 kJ'],
      ['U21a', '200 Cal', '200 kcal'],
      ['U21b', '200 kcal', '200 kcal'],
      ['U21c', '200 calories', '200 kcal'],
      ['U22', '1 kJ to cal', '0.239 kcal'],
      ['U23', '60 fps', '!Unknown unit fps'],
    ],
    34,
  )
})

/** The summary totals for a sheet, as the panel shows them */
function totals(text: string): string[] {
  const summary = deriveSummary(evaluateDocument(text.split('\n')).lines, null)
  return summary.totals.map((total) => {
    const { number, unit } = formatTotal(total)
    return unit ? `${number} ${unit}` : number
  })
}

describe('§6.5 spellings and the summary (ADR-20260930-023)', () => {
  beforeEach(() => {
    vi.useFakeTimers({ toFake: ['Date'] })
    vi.setSystemTime(new Date(2026, 8, 30, 12))
  })
  afterEach(() => {
    vi.useRealTimers()
  })

  const rows: Array<[id: string, sheet: string, expected: string[]]> = [
    ['S1', '48 in\n48 inches', ['96 in']],
    ['S2', '1 day\n3 days\ndays until 12/25/2026', ['90 days']],
    ['S4', '3 months\n1 month', ['4 months']],
    ['S5', '5 kg to lb\n1 kg to lb', ['13.22 lb']],
    ['S6', '$10 / 3\n$10 / 3\n$10 / 3', ['9.99 USD']],
    ['S7', '30 min\n1 h\n45 s', ['1 h 30 min 45 s']],
    ['S8', '500 GB at 100 Mbps\n1 h', ['12 h 6 min 40 s']],
    ['S9', '5 gb\n500 MB', ['5 GB', '500 MB']],
    ['S10', '2 months\n1 year', ['2 months', '1 year']],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(9)
  })
  it.each(rows)('%s', (_id, sheet, expected) => {
    expect(totals(sheet)).toEqual(expected)
  })

  it('S1: both rows show `in`', () => {
    const lines = evaluateDocument(['48 in', '48 inches']).lines
    expect(lines.map(shown)).toEqual(['48 in', '48 in'])
  })

  it('S2: `days until` still shows days, and keys with the other clock times', () => {
    const line = lastLine('days until 12/25/2026')
    expect(shown(line)).toBe('86 days')
    expect(line.unitKey).toBe('time')
    expect(line.magnitude).toBe(86 * 86_400)
  })

  it('S3: 5 yards shows yd', () => {
    expect(outcome('5 yards')).toBe('5 yd')
  })

  it('S4: rows show month and months', () => {
    const lines = evaluateDocument(['3 months', '1 month']).lines
    expect(lines.map(shown)).toEqual(['3 months', '1 month'])
  })
})

describe('§6.6 currency (ADR-20260930-022)', () => {
  table(
    [
      ['M1', '$100 / $4', '25'],
      ['M2', '€100 / €4', '25'],
      ['M3', '$60 / $20 * 100', '300'],
      ['M4', '€100 / $4', '27.173913'],
      ['M5', '$5 * $3', '!Money arithmetic: USD × USD'],
      ['M6a', '1 / $4', '!Money arithmetic: number / USD'],
      ['M6b', '10 / $2', '!Money arithmetic: number / USD'],
      ['M7', '€100 - 10%', '90.00 EUR'],
      ['M8', '€100 - 10', '90.00 EUR'],
      ['M9', 'rate = 138 EUR\nnights = 3\nstay = rate × nights', '414.00 EUR'],
      ['M10', 'rate = 138 EUR\nnights = 3\nstay = rate × nights\nstay in USD', '450.00 USD'],
      ['M11', '€50 + $10', '64.35 USD'],
      ['M12', '0.5 BTC in USD', '45,000.00 USD'],
      ['M13', '5 in EUR', '5.00 EUR'],
      ['M14a', '5 kg in EUR', '!Incompatible units: kg to EUR'],
      ['M14b', '5 in to EUR', '!Incompatible units: in to EUR'],
      ['M15', '€100 - 10 in USD', '!Needs a unit: 10 (EUR, USD)'],
      ['M16a', '5$', '5.00 USD'],
      ['M16b', '5 $', '5.00 USD'],
      ['M16c', '5$ + 1', '6.00 USD'],
      ['M17', 'rate = €50\n$rate', '!Money arithmetic: $ before EUR'],
      ['M18', 'price = 50\n$price', '50.00 USD'],
      ['M19', '$5 > $3', '1'],
      ['M20', '€0.10 + €0.20', '0.30 EUR'],
      // Changed by N2: money divided by a measurement is a price
      ['M21', '$100 / 5 kg', '20.00 USD/kg'],
    ],
    25,
  )

  it('M20: the amount is exact and value is USD', () => {
    const line = lastLine('€0.10 + €0.20')
    expect(line.magnitude).toBe(0.3)
    expect(Math.abs((line.value ?? 0) - 0.3 * (1 / 0.92))).toBeLessThan(1e-9)
  })

  it('the rates are not in scope: a currency word that reaches the parser as a name is refused (M22)', () => {
    // `$btc` hands `btc` to the parser as a name (quantify only rewrites a
    // bare coin word); with the rates in scope it would be 90,000.00 USD
    expect(outcome('$btc')).toBe('!undefined variable: btc')
    expect(outcome('2 * BTC')).toBe('2 BTC')
  })

  it('a ratio of two amounts in one currency is a plain number: $10 / $5, rent / budget', () => {
    expect(outcome('$10 / $5')).toBe('2')
    expect(outcome('rent = $1,500\nbudget = $3,000\nrent / budget')).toBe('0.5')
    expect(lastLine('rent = $1,500\nbudget = $3,000\nrent / budget').unit).toBeUndefined()
  })
})

describe('a variable named like a unit no longer hijacks the unit', () => {
  table(
    [
      ['metres target', 'm = $50\ntrip = 100 km in m', '100,000 m'],
      ['minutes target', 'min = $5\ncall = 2 h in min', '120 min'],
      ['hours after a number', 'h = $20\nother = 3 h', '3 h'],
      ['the variable itself', 'h = $20\nh * 2', '40.00 USD'],
    ],
    4,
  )
})

describe('§6.7 percent with quantities', () => {
  table(
    [
      ['P1', '5 km + 10%', '5.5 km'],
      ['P2', '5 km - 10%', '4.5 km'],
      ['P3', '20% of 5 kg', '1 kg'],
      ['P4', '20% off $80', '64.00 USD'],
      ['P5', '20% on 50 kg', '60 kg'],
      ['P6', '10% + 5 km', '5.5 km'],
      ['P7', '5 km × 10%', '0.5 km'],
      ['P8', '5 km / 20%', '25 km'],
      ['P9', '10% - 5 km', '!Percent arithmetic: take a percent from an amount, as in 100 - 20%'],
      ['P10', 'vat = 20%\n$100 + vat', '120.00 USD'],
      ['P11', '5 km + 10% of 2 km', '5.2 km'],
      ['P12', '$25/h + 10%', '27.50 USD/h'],
      ['P13', '20% off $80/day', '64.00 USD/day'],
    ],
    13,
  )
})

describe('§6.8 money rates (Q3)', () => {
  table(
    [
      ['R1', '$25/h', '25.00 USD/h'],
      ['R2a', '$25 per hour', '25.00 USD/h'],
      ['R2b', '25 USD/h', '25.00 USD/h'],
      ['R2c', '$25/hr', '25.00 USD/h'],
      ['R2d', '$25/hour', '25.00 USD/h'],
      ['R3', '€150/day', '150.00 EUR/day'],
      ['R4', '$300/week', '300.00 USD/week'],
      ['R5', '$2,000/month', '2,000.00 USD/month'],
      ['R6', '$60,000/year', '60,000.00 USD/year'],
      ['R7', '0.001 BTC/day', '0.001 BTC/day'],
      ['R8', '$25/h to /day', '600.00 USD/day'],
      ['R9', '$25/h in $/week', '4,200.00 USD/week'],
      ['R10', '$25/h to /min', '0.42 USD/min'],
      ['R11', '$300/week to /day', '42.86 USD/day'],
      ['R12', '$2,000/month to /year', '24,000.00 USD/year'],
      ['R13', '$60,000/year to /month', '5,000.00 USD/month'],
      ['R14a', '$2,000/month to /day', '!Calendar units: month and day'],
      ['R14b', '$60,000/year to /h', '!Calendar units: year and h'],
      ['R15', '$60,000 / 2080 h', '28.85 USD/h'],
      ['R16', '$25/h × 40 h', '1,000.00 USD'],
      ['R17', '$25/h × 4 days', '2,400.00 USD'],
      ['R18', 'wage = $25/h\nwage × 4 days', '2,400.00 USD'],
      ['R19', '$2,000/month × 12 months', '24,000.00 USD'],
      ['R20', '$2,000/month × 1 year', '24,000.00 USD'],
      ['R21', '$2,000/month × 30 days', '!Calendar units: month and day'],
      ['R22', '$20/day + $300/week', '440.00 USD/week'],
      ['R23', '€150/day + $20/day', '183.04 USD/day'],
      ['R24', '$25/h + $5', '!Unit mismatch: USD/h + USD'],
      ['R25', 'wage = $25/h\nwage + 5', '30.00 USD/h'],
      ['R26', '$25/h + 5', '!Needs a unit: 5 (USD, h)'],
      ['R27', '($50/h) / ($25/h)', '2'],
      ['R28', '$600/day / ($25/h)', '1'],
      ['R29', '$1,000 / 40 h', '25.00 USD/h'],
      ['R30', '$1,000 / 2 weeks', '500.00 USD/week'],
      ['R31', '$1,000 / ($25/h)', '1 day 16 h'],
      ['R31b', '$1,000 / ($25/h) to h', '40 h'],
      ['R32', '€150/day in $/day', '163.04 USD/day'],
      ['R33', '€150/day in $/week', '1,141.30 USD/week'],
      ['R34', '$30 × 4 days', '120.00 USD'],
      ['R35', '4 days × $30', '120.00 USD'],
      ['R36', '$30 × 90 min', '2,700.00 USD'],
      ['R37', '$30/h × 90 min', '45.00 USD'],
      ['R38', '$2,000 × 12 months', '24,000.00 USD'],
      ['R39', 't = 1 h + 30 min\n$30 × t', '!Money arithmetic: USD × computed time'],
      ['R40', '$30 × (1 h 30 min)', '!Money arithmetic: USD × computed time'],
      ['R41a', '$25/h × $2', '!Money arithmetic: USD/h × USD'],
      ['R41b', '$25/h × $25/h', '!Money arithmetic: USD/h × USD/h'],
      ['R42', '$25/h / 2 h', '!Money arithmetic: USD/h / h'],
      ['R43', '$25/h × 40', '1,000.00 USD/h'],
      ['R44', '$25/h to week', '!Incompatible units: USD/h to week'],
      // N3: implicit per follows the time unit typed
      ['N3a', '$25 × 40 h', '1,000.00 USD'],
    ],
    51,
  )

  it('F6.2: a rate is never read with the implicit per rule, in the same sheet', () => {
    const lines = evaluateDocument(['$25/h × 4 days', '$30 × 4 days']).lines
    expect(lines.map(shown)).toEqual(['2,400.00 USD', '120.00 USD'])
  })

  it('rate lines have no magnitude and value is USD per the shown period', () => {
    const line = lastLine('€150/day')
    expect(line.magnitude).toBeUndefined()
    expect(line.unitKey).toBe('EUR/day')
    expect(line.value).toBeCloseTo(163.043478, 5)
  })
})

describe('§6.8 rate totals', () => {
  const rows: Array<[id: string, sheet: string, totals: string[], caption: string]> = [
    // `pay` uses the value line `hours`, so `hours` counts through `pay`
    ['wage, hours, pay', 'wage = $25/h\nhours = 40 h\npay = wage × hours', ['1,000.00 USD'], '1 value.'],
    ['two rates and an amount', '$25/h\n$30/h\n$500', ['500.00 USD'], '1 value.'],
    ['a monthly rent for a year', 'rent = $2,000/month\nrent × 12 months\n$150', ['24,150.00 USD'], '2 values.'],
    // QA 2026-10-01: a sheet of only rates says why it has no TOTAL
    ['only rates', '$25/h\n$30/h', [], "These lines are readings or rates, such as °F, km/h or $/h, so JotCalc doesn't add them up."],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(4)
  })
  it.each(rows)('%s', (_id, sheet, expected, caption) => {
    const summary = deriveSummary(evaluateDocument(sheet.split('\n')).lines, null)
    expect(summary.totals.map((total) => Object.values(formatTotal(total)).filter(Boolean).join(' '))).toEqual(expected)
    expect(summaryCaption(summary)).toBe(caption)
  })

  it('sections: Job 320.00 USD, Fun 60.00 USD, Total 380.00 USD', () => {
    const lines = evaluateDocument(['## Job', 'rate = $40/h', 'rate × 8 h', '## Fun', '$60']).lines
    const summary = deriveSummary(lines, null)
    expect(summary.totals.map((total) => formatTotal(total))).toEqual([{ number: '380.00', unit: 'USD' }])
    expect(summary.sections.map((section) => section.totals.map((total) => formatTotal(total).number))).toEqual([
      ['320.00'],
      ['60.00'],
    ])
  })
})

describe('N2 prices per unit (Solar-io)', () => {
  table(
    [
      ['N2a', '$4/kg × 2.5 kg', '10.00 USD'],
      ['N2b', '2.5 kg × $4/kg', '10.00 USD'],
      ['N2c', '$4/kg × 2 lb', '3.63 USD'],
      ['N2d', '$3.50/gal × 12 gal', '42.00 USD'],
      ['N2e', '$3.50/gal × 10 L', '9.25 USD'],
      ['N2f', '$12/sqft × 150 sqft', '1,800.00 USD'],
      ['N2g', '$4 per kg', '4.00 USD/kg'],
      ['N2h', '€2/kg in $/kg', '2.17 USD/kg'],
      ['N2i', '$4/kg to /lb', '1.81 USD/lb'],
      ['N2j', '$4/kg + $1/kg', '5.00 USD/kg'],
      // The larger denominator wins: $1/lb is 2.2046… USD/kg
      ['N2k', '$4/kg + $1/lb', '6.20 USD/kg'],
      ['N2l', '$10 / 2.5 kg', '4.00 USD/kg'],
      ['N2m', '($8/kg) / ($4/kg)', '2'],
      ['N2n', '$4/kg × 2 L', '!Money arithmetic: USD/kg × L'],
      ['N2o', '$4/kg + $1', '!Unit mismatch: USD/kg + USD'],
      ['N2p', '$4/kg × $1/kg', '!Money arithmetic: USD/kg × USD/kg'],
      ['N2q', '$4 × 2.5 kg', '!Money arithmetic: USD × kg'],
    ],
    17,
  )

  it('a price line has no magnitude and is never totalled', () => {
    const lines = evaluateDocument(['$4/kg', '$10']).lines
    expect(lines[0].magnitude).toBeUndefined()
    expect(totals('$4/kg\n$10')).toEqual(['10.00 USD'])
  })
})

describe('§6.9 time display (Q7, N4)', () => {
  table(
    [
      ['typed 90 min', '90 min', '90 min'],
      ['computed 90 min', '45 min × 2', '1 h 30 min'],
      ['typed 1.5 h', '1.5 h', '1.5 h'],
      ['3 h / 2', '3 h / 2', '1 h 30 min'],
      ['1h + 30min', '1h + 30min', '1 h 30 min'],
      ['3 days + 4 h', '3 days + 4 h', '3 days 4 h'],
      ['30 s + 15 s', '30 s + 15 s', '45 s'],
      ['4.5 h / 2', '4.5 h / 2', '2 h 15 min'],
      ['1 s / 2', '1 s / 2', '0.5 s'],
      ['100 s / 3', '100 s / 3', '33.33 s'],
      ['1 min / 7', '1 min / 7', '8.57 s'],
      ['10 min / 7', '10 min / 7', '1 min 26 s'],
      ['59.999 s × 1', '59.999 s × 1', '59.999 s'],
      ['59.99999 s × 1', '59.99999 s × 1', '1 min'],
      ['0.0001 h × 1', '0.0001 h × 1', '0.36 s'],
      ['typed 1 week', '1 week', '1 week'],
      ['3 days + 4 days', '3 days + 4 days', '7 days'],
      ['1 week × 1', '1 week × 1', '7 days'],
      ['200 days × 2', '200 days × 2', '400 days'],
      ['1 day + 1 s', '1 day + 1 s', '1 day 1 s'],
      ['30 min - 2 h', '30 min - 2 h', '-1 h 30 min'],
      ['-(90 s × 1)', '-(90 s × 1)', '-1 min 30 s'],
      ['transfer', '500 GB at 100 Mbps', '11 h 6 min 40 s'],
      // N4: at most three parts, the last rounded half-up
      ['10 TB at 10 Mbps', '10 TB at 10 Mbps', '92 days 14 h 13 min'],
      ['1 h 30 min to min', '1 h 30 min to min', '90 min'],
      ['1 h 30 min to h', '1 h 30 min to h', '1.5 h'],
      ['5400 s to h', '5400 s to h', '1.5 h'],
      ['N4 8,000,000 s', '8,000,000 s + 0 s', '92 days 14 h 13 min'],
      ['N4 1 h 29 min 40 s', '1 h + 29 min + 40 s', '1 h 29 min 40 s'],
      ['N4 rounds up to 2 days 4 h', '2 days + 3 h + 59 min + 50 s', '2 days 4 h'],
      ['N4 59 min 59.6 s', '59 min + 59.6 s', '1 h'],
      ['N4 negative', '0 s - 8,000,000 s', '-92 days 14 h 13 min'],
    ],
    32,
  )

  it('a composite copies exactly what the cell shows', () => {
    for (const sheet of ['45 min × 2', '500 GB at 100 Mbps', '10 TB at 10 Mbps', '30 min - 2 h']) {
      const line = lastLine(sheet)
      expect(line.unit).toBeUndefined()
      expect(copyTextForResult(line)).toBe(line.display)
    }
  })

  it('a single-unit time copies as number and unit', () => {
    expect(copyTextForResult(lastLine('90 min'))).toBe('90 min')
  })

  it('N4: magnitude stays the uncapped whole seconds', () => {
    expect(lastLine('8,000,000 s + 0 s').magnitude).toBe(8_000_000)
    expect(lastLine('59 min + 59.6 s').magnitude).toBe(3600)
  })
})

describe('§6.10 rounding', () => {
  table(
    [
      ['typed', '1.125 in', '1.125 in'],
      ['name passes typed through', 'x = 1.125 in\nx', '1.125 in'],
      ['computed', '1.125 in * 2', '2.25 in'],
      ['1 ft + 1 in', '1 ft + 1 in', '1.08 ft'],
      ['0.001 mm * 3', '0.001 mm * 3', '0.003 mm'],
    ],
    5,
  )

  it('1 ft + 1 in: magnitude 1.08, value exact', () => {
    const line = lastLine('1 ft + 1 in')
    expect(line.magnitude).toBe(1.08)
    expect(line.value).toBeCloseTo(1.0833333, 6)
  })
})

describe('§6.11 dates and quantities', () => {
  table(
    [
      ['metres after a number', 'x = 5\nx + 6m', '11 m'],
      ['6 metres on their own', '6m', '6 m'],
      ['start + d is date arithmetic', 'start = date("2026-10-12")\nd = 3 days\nstart + d', '!Date arithmetic: add days, weeks, months or years to a date'],
      ['today + 2h is refused', 'today + 2h', '!Date arithmetic: add days, weeks, months or years to a date'],
      ['start + 6 weeks is a calendar step', 'start = date("2026-10-12")\nstart + 6 weeks', 'Nov 23 2026'],
      // QA round 4: diffDays is a day quantity, so hours come from `to h` (× 24 is refused, Solar-io 2026-10-01)
      ['diffDays converts to hours', 'diffDays(date("2026-01-01"), date("2026-03-28")) to h', '2,064 h'],
      ['1 month to days', '1 month to days', '!Calendar units: month and day'],
    ],
    7,
  )
})

describe('§6.12 calendar against clock time (N1)', () => {
  table(
    [
      ['exact', '$2,000/month × 12 months', '24,000.00 USD'],
      ['to /year', '$2,000/month to /year', '24,000.00 USD/year'],
      ['to /month', '$60,000/year to /month', '5,000.00 USD/month'],
      ['1 year + 1 month', '1 year + 1 month', '1.08 years'],
      ['18 months to years', '18 months to years', '1.5 years'],
      ['1 year to days', '1 year to days', '!Calendar units: year and day'],
      ['3 months to days', '3 months to days', '!Calendar units: month and day'],
      ['1 month + 3 days', '1 month + 3 days', '!Calendar units: month and day'],
      ['salary to /h', '$60,000/year to /h', '!Calendar units: year and h'],
    ],
    9,
  )
})

describe('R5: a measurement is never true or false (?:, and, or, not, if)', () => {
  table(
    [
      ['0 kg ?', '0 kg ? 1 : 2', '!Measurement as a condition: kg'],
      ['5 kg ?', '5 kg ? 1 : 2', '!Measurement as a condition: kg'],
      ['a comparison of quantities still works', '(5 kg > 3 kg) ? 1 : 2', '1'],
      ['a false comparison', '(500 g > 1 kg) ? 1 : 2', '2'],
      ['$0 ?', '$0 ? 1 : 2', '!Measurement as a condition: USD'],
      ['$5 ?', '$5 ? 1 : 2', '!Measurement as a condition: USD'],
      ['a money comparison', '($5 > $3) ? 1 : 2', '1'],
      ['0% is its fraction, false', '0% ? 1 : 2', '2'],
      ['20% is its fraction, true', '20% ? 1 : 2', '1'],
      ['a percent name', 'vat = 0%\nvat ? 1 : 2', '2'],
      ['a measurement name', 'w = 0 kg\nw ? 1 : 2', '!Measurement as a condition: kg'],
      ['and, left', '5 kg and 1', '!Measurement as a condition: kg'],
      ['and, right', '1 and 0 kg', '!Measurement as a condition: kg'],
      ['or, left', '0 kg or 0', '!Measurement as a condition: kg'],
      ['or, right with a percent', '0 or 0%', '0'],
      ['not', 'not 5 kg', '!Measurement as a condition: kg'],
      ['not a percent', 'not 0%', '1'],
      ['if', 'if(0 kg, 1, 2)', '!Measurement as a condition: kg'],
      ['if with a percent', 'if(0%, 1, 2)', '2'],
      ['nested in a branch', '1 ? (0 kg ? 1 : 2) : 3', '!Measurement as a condition: kg'],
      ['a measurement as a branch is fine', '(2 > 1) ? 5 kg : 3 kg', '5 kg'],
    ],
    21,
  )
})

describe('merge with main: dates before units (ADR-028), exact fiat totals (ADR-017 addendum)', () => {
  table(
    [
      ['short year beside a unit', '12/25/26 km', '!Date with a short year: 12/25/26'],
      ['short year after a currency sign', '$12/25/26', '!Date with a short year: 12/25/26'],
      ['short year before a currency word', '12/25/26 EUR', '!Date with a short year: 12/25/26'],
      ['short year with a span', '12/25/26 + 3 days', '!Date with a short year: 12/25/26'],
      ['short year before a conversion', '12/25/26 to days', '!Date with a short year: 12/25/26'],
      ['a full date takes a span', '12/25/2026 + 3 days', 'Dec 28 2026'],
      ['a unit glued to a short-year shape is division, refused', '12/25/26km', '!Number divided by a unit: 0.48 / km'],
    ],
    7,
  )

  it('fiat totals stay exact beside a time total grouped by unitKey', () => {
    expect(totals('1 JPY to USD\n1 JPY to USD\n1 JPY to USD\n30 min\n1 h')).toEqual(['0.0192 USD', '1 h 30 min'])
  })
})

describe('unit-set rule (R9 in §11.4): a two-unit line does not leak into the next', () => {
  it('5 km + 500 m + 20 then 5 m + 1', () => {
    const lines = evaluateDocument(['5 km + 500 m + 20', '5 m + 1']).lines
    expect(lines.map(shown)).toEqual(['!Needs a unit: 20 (km, m)', '6 m'])
  })

  // QA round 2 (ADR-018 addendum): every plain number added to a time is
  // refused now, so the time rule answers before the unit-set rule does
  it('a number beside a computed time is refused', () => {
    expect(outcome('t = 1 h + 30 min\nt + 5')).toBe('!Time needs a unit: 5 (h)')
  })
})

/** Type `keys` one at a time through the ledger's pipeline (lesson 1) */
function typed(keys: string): string {
  let state = { content: '', caret: 0 }
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state.content.trimEnd()
}

describe('typed through the editor (its text is what the engine reads)', () => {
  const cases: Array<[keys: string, editorText: string, result: string]> = [
    ['48 in ', '48 in', '48 in'],
    ['board = 48 in\nboard * 2 ', 'board = 48 in\nboard × 2', '96 in'],
    ['5 km + 500 m ', '5 km + 500 m', '5.5 km'],
    ['5km + 500m ', '5km + 500m', '5.5 km'],
    ['5 km - 500 m ', '5 km − 500 m', '4.5 km'],
    ['$25/h * 40 h ', '$25 ÷ h × 40 h', '1,000.00 USD'],
    ['$25/h ', '$25 ÷ h', '25.00 USD/h'],
    ['$2000/month * 12 months ', '$2,000 ÷ month × 12 months', '24,000.00 USD'],
    ['$30 * 4 days ', '$30 × 4 days', '120.00 USD'],
    ['$10 / $5 ', '$10 ÷ $5', '2'],
    ['100 °F to °C ', '100 °F to °C', '37.78 °C'],
    ['-40 F to C ', '− 40 F to C', '-40 °C'],
    ['1 h 30 min ', '1 h 30 min', '1 h 30 min'],
    ['60 mph to km/h ', '60 mph to km ÷ h', '96.56 km/h'],
    ['500 GB / 10 MB/s ', '500 GB ÷ 10 MB ÷ s', '13 h 53 min 20 s'],
    ['500 GB at 100 MB/s ', '500 GB at 100 MB ÷ s', '1 h 23 min 20 s'],
    ['8 L/100km to mpg ', '8 L ÷ 100km to mpg', '29.4 mpg'],
    ['30 mpg to L/100km ', '30 mpg to L ÷ 100km', '7.84 L/100km'],
    ['$25/h to /day ', '$25 ÷ h to ÷ day', '600.00 USD/day'],
    ['€150/day in $/day ', '€150 ÷ day in $ ÷ day', '163.04 USD/day'],
    ['4096 MB to GB ', '4,096 MB to GB', '4.096 GB'],
    ['2000 cal to kJ ', '2,000 cal to kJ', '8,368 kJ'],
    ['5400 s to h ', '5,400 s to h', '1.5 h'],
    ['(3 m)^2 ', '(3 m)^2', '9 m²'],
    ['1e-3 km in m ', '1e-3 km in m', '1 m'],
    ['$4/kg * 2 lb ', '$4 ÷ kg × 2 lb', '3.63 USD'],
    ['m = $50\ntrip = 100 km in m ', 'm = $50\ntrip = 100 km in m', '100,000 m'],
    ['10 mb/s ', '10 mb ÷ s', '!Ambiguous unit: mb/s (MB/s megabytes/s, Mbps megabits/s)'],
  ]
  it('has every case', () => {
    expect(cases).toHaveLength(28)
  })
  it.each(cases)('typed: %j', (keys, editorText, result) => {
    const text = typed(keys)
    expect(text).toBe(editorText)
    expect(outcome(text)).toBe(result)
  })
})
