import { beforeEach, afterEach, describe, expect, it } from 'vitest'
import { Parser } from 'expr-eval-fork'
import { convertTo, installQuantityOps, Quantity, runInLine } from '../../src/modules/engine/quantity'
import { Percent } from '../../src/modules/engine/percent'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { moneyUnit, parseTargetUnit, perUnit, unitByKey } from '../../src/modules/engine/units'
import type { Unit } from '../../src/modules/engine/units'

/**
 * The operator table (design §5.4.3), one row per line, on Quantity objects
 * evaluated by a parser with the measurement rules installed. Expected values
 * are literals.
 */

const parser = new Parser()
installQuantityOps(parser)

const unit = (key: string) => (unitByKey(key) ?? moneyUnit(key)) as Unit
const q = (amount: number, key: string, typed = true) => new Quantity(amount, unit(key), typed)
const rate = (amount: number, currency: string, per: string) => new Quantity(amount, perUnit(currency, unit(per)), true)

/** `a op b` evaluated with the line unit set `keys` */
function run(expr: string, scope: Record<string, unknown>, keys: string[] = []): unknown {
  return runInLine(new Set(keys), () => parser.evaluate(expr, scope as Parameters<typeof parser.evaluate>[1]))
}

/** A result as `amount symbol`, a plain number, or `!error` */
function show(fn: () => unknown): string {
  try {
    const value = fn()
    if (value instanceof Quantity) return `${Number(value.amount.toPrecision(12))} ${value.unit.symbol}`
    if (typeof value === 'boolean') return String(value)
    return String(Number((value as number).toPrecision(12)))
  } catch (error) {
    return `!${(error as Error).message}`
  }
}

const saved = { ...currencyRates }
beforeEach(() => {
  Object.assign(currencyRates, { USD: 1, EUR: 0.92 })
})
afterEach(() => {
  Object.assign(currencyRates, saved)
})

describe('Quantity', () => {
  it('valueOf throws, so a measurement never quietly becomes a number', () => {
    expect(() => Number(q(9, 'kg'))).toThrow('Measurement used as a plain number')
    expect(() => +q(1, 'm')).toThrow('Measurement used as a plain number')
    expect(() => Math.sqrt(q(9, 'kg') as unknown as number)).toThrow('Measurement used as a plain number')
  })
})

describe('§5.4.3 operator table', () => {
  const rows: Array<[row: string, expr: string, scope: Record<string, unknown>, keys: string[], expected: string]> = [
    ['Q + Q same kind, larger unit', 'a + b', { a: q(5, 'km'), b: q(500, 'm') }, [], '5.5 km'],
    ['Q + Q is order-independent', 'b + a', { a: q(5, 'km'), b: q(500, 'm') }, [], '5.5 km'],
    ['Q − Q', 'a - b', { a: q(5, 'km'), b: q(500, 'm') }, [], '4.5 km'],
    ['two currencies in USD', 'a + b', { a: q(50, 'EUR'), b: q(10, 'USD') }, [], '64.347826087 USD'],
    ['rate sum takes the longer period', 'a + b', { a: rate(20, 'USD', 'day'), b: rate(300, 'USD', 'week') }, [], '440 USD/week'],
    ['different kinds', 'a + b', { a: q(5, 'kg'), b: q(3, 'm') }, [], '!Unit mismatch: kg + m'],
    ['rate and money', 'a + b', { a: rate(25, 'USD', 'h'), b: q(5, 'USD') }, [], '!Unit mismatch: USD/h + USD'],
    ['calendar and clock', 'a + b', { a: q(1, 'month'), b: q(3, 'day') }, [], '!Calendar units: month and day'],
    ['Q + n, one-unit line', 'a + 1', { a: q(5, 'm') }, ['m'], '6 m'],
    ['n + Q, one-unit line', '1 + a', { a: q(5, 'm') }, ['m'], '6 m'],
    ['Q + n, two-unit line', 'a + 20', { a: q(5, 'km') }, ['km', 'm'], '!Needs a unit: 20 (km, m)'],
    ['T + n shifts', 'a + 1', { a: q(100, 'degF') }, ['degF'], '101 °F'],
    ['T + n shifts even beside another unit', 'a + 1', { a: q(100, 'degF') }, ['degF', 'degC'], '101 °F'],
    ['T + T', 'a + b', { a: q(32, 'degF'), b: q(32, 'degF') }, [], '!Temperature arithmetic: °F + °F'],
    ['n − T', '1 - a', { a: q(32, 'degF') }, ['degF'], '!Temperature arithmetic: number - °F'],
    ['T + P', 'a + p', { a: q(100, 'degF'), p: new Percent(0.1) }, [], '!Temperature arithmetic: °F + %'],
    ['Q + P', 'a + p', { a: q(5, 'km'), p: new Percent(0.1) }, [], '5.5 km'],
    ['P + Q', 'p + a', { a: q(5, 'km'), p: new Percent(0.1) }, [], '5.5 km'],
    ['P − Q', 'p - a', { a: q(5, 'km'), p: new Percent(0.1) }, [], '!Percent arithmetic: take a percent from an amount, as in 100 - 20%'],
    ['Q × n', 'a * 2', { a: q(48, 'in') }, [], '96 in'],
    ['n × Q', '2 * a', { a: q(48, 'in') }, [], '96 in'],
    ['Q ÷ n', 'a / 2', { a: q(48, 'in') }, [], '24 in'],
    ['Q × P', 'p * a', { a: q(5, 'kg'), p: new Percent(0.2) }, [], '1 kg'],
    ['Q ÷ P', 'a / p', { a: q(5, 'km'), p: new Percent(0.2) }, [], '25 km'],
    ['T × n', 'a * 2', { a: q(100, 'degF') }, [], '!Temperature arithmetic: °F × number'],
    ['n ÷ Q', '1 / a', { a: q(5, 'kg') }, [], '!Number divided by a unit: 1 / kg'],
    ['n ÷ $', '1 / a', { a: q(4, 'USD') }, [], '!Money arithmetic: number / USD'],
    ['Q ÷ Q same kind', 'a / b', { a: q(10, 'km'), b: q(500, 'm') }, [], '20'],
    ['$ ÷ $', 'a / b', { a: q(100, 'USD'), b: q(4, 'USD') }, [], '25'],
    ['R ÷ R', 'a / b', { a: rate(50, 'USD', 'h'), b: rate(25, 'USD', 'h') }, [], '2'],
    ['$ ÷ t is a rate', 'a / b', { a: q(1000, 'USD'), b: q(40, 'h') }, [], '25 USD/h'],
    ['$ ÷ Q is a price (N2)', 'a / b', { a: q(10, 'USD'), b: q(2.5, 'kg') }, [], '4 USD/kg'],
    ['R × t', 'a * b', { a: rate(25, 'USD', 'h'), b: q(4, 'day') }, [], '2400 USD'],
    ['t × R', 'b * a', { a: rate(25, 'USD', 'h'), b: q(4, 'day') }, [], '2400 USD'],
    ['$ ÷ R is a time', 'a / b', { a: q(1000, 'USD'), b: rate(25, 'USD', 'h') }, [], '40 h'],
    ['$ × typed t: implicit per', 'a * b', { a: q(30, 'USD'), b: q(4, 'day') }, [], '120 USD'],
    ['$ × computed t', 'a * b', { a: q(30, 'USD'), b: q(1.5, 'h', false) }, [], '!Money arithmetic: USD × computed time'],
    ['$ × $', 'a * b', { a: q(5, 'USD'), b: q(3, 'USD') }, [], '!Money arithmetic: USD × USD'],
    ['$ × R', 'a * b', { a: q(5, 'USD'), b: rate(3, 'USD', 'h') }, [], '!Money arithmetic: USD × USD/h'],
    ['R ÷ t', 'a / b', { a: rate(25, 'USD', 'h'), b: q(2, 'h') }, [], '!Money arithmetic: USD/h / h'],
    ['t ÷ $', 'b / a', { a: q(5, 'USD'), b: q(2, 'h') }, [], '!Money arithmetic: h / USD'],
    ['$ × non-time Q', 'a * b', { a: q(5, 'USD'), b: q(2, 'kg') }, [], '!Money arithmetic: USD × kg'],
    ['compose to a known kind', 'a / b', { a: q(10, 'km'), b: q(2, 'h') }, [], '5 km/h'],
    ['compose kW × h', 'a * b', { a: q(2, 'kW'), b: q(3, 'h') }, [], '6 kWh'],
    ['compose to nothing known', 'a * b', { a: q(5, 'kg'), b: q(3, 'm') }, [], '!No unit for kg·m'],
    ['÷ 0', 'a / 0', { a: q(10, 'USD') }, [], "!Can't divide by zero"],
    ['÷ 0 kg', 'a / b', { a: q(10, 'kg'), b: q(0, 'kg') }, [], "!Can't divide by zero"],
    ['% 0', 'a % 0', { a: q(10, 'm') }, ['m'], "!Can't divide by zero"],
    ['Q % Q', 'a % b', { a: q(7, 'm'), b: q(2, 'm') }, [], '1 m'],
    ['Q ^ 2', 'a ^ 2', { a: q(3, 'm') }, [], '9 m²'],
    ['Q ^ 3', 'a ^ 3', { a: q(2, 'cm') }, [], '8 cm³'],
    ['Q ^ 0.5', 'a ^ 0.5', { a: q(3, 'm') }, [], '!Unit power: m^0.5'],
    ['n ^ Q', '2 ^ a', { a: q(3, 'm') }, [], '!Unit power: number^m'],
    ['compare same kind', 'a > b', { a: q(5, 'km'), b: q(500, 'm') }, [], 'true'],
    ['compare temperatures through kelvin', 'a > b', { a: q(100, 'degF'), b: q(37, 'degC') }, [], 'true'],
    ['compare different kinds', 'a > b', { a: q(5, 'kg'), b: q(5, 'm') }, [], '!Unit mismatch: kg vs m'],
    ['equal across units', 'a == b', { a: q(1, 'km'), b: q(1000, 'm') }, [], 'true'],
    ['unary minus', '-a', { a: q(40, 'degF') }, [], '-40 °F'],
    ['unary plus', '+a', { a: q(40, 'degF') }, [], '40 °F'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(59)
  })
  it.each(rows)('%s', (_row, expr, scope, keys, expected) => {
    expect(show(() => run(expr, scope, keys))).toBe(expected)
  })
})

describe('§5.4.6 functions', () => {
  const rows: Array<[row: string, expr: string, scope: Record<string, unknown>, keys: string[], expected: string]> = [
    ['round keeps the unit', 'round(a)', { a: q(5.46, 'kg') }, [], '5 kg'],
    ['round a temperature', 'round(a)', { a: q(98.64, 'degF') }, [], '99 °F'],
    ['abs', 'abs(a)', { a: q(-3, 'm') }, [], '3 m'],
    ['abs refuses a temperature', 'abs(a)', { a: q(-40, 'degF') }, [], '!Measurement in a function: abs'],
    ['roundTo', 'roundTo(a, 1)', { a: q(5.456, 'kg') }, [], '5.5 kg'],
    ['max returns the operand as it is', 'max(a, b)', { a: q(1, 'km'), b: q(500, 'm') }, [], '1 km'],
    ['max with a plain number', 'max(a, 3)', { a: q(5, 'kg') }, ['kg'], '5 kg'],
    ['min of different kinds', 'min(a, b)', { a: q(5, 'kg'), b: q(3, 'm') }, [], '!Unit mismatch: kg vs m'],
    ['sin of an angle', 'sin(a)', { a: q(90, 'deg') }, [], '1'],
    ['sin of a length', 'sin(a)', { a: q(90, 'm') }, [], '!Measurement in a function: sin'],
    ['sqrt', 'sqrt(a)', { a: q(9, 'kg') }, [], '!Measurement in a function: sqrt'],
    ['hypot', 'hypot(a, b)', { a: q(3, 'm'), b: q(4, 'm') }, [], '!Measurement in a function: hypot'],
    ['pow', 'pow(a, 2)', { a: q(3, 'm') }, [], '!Measurement in a function: pow'],
    ['if passes measurements through', 'if(1, a, b)', { a: q(3, 'm'), b: q(4, 'm') }, [], '3 m'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(14)
  })
  it.each(rows)('%s', (_row, expr, scope, keys, expected) => {
    expect(show(() => run(expr, scope, keys))).toBe(expected)
  })
})

describe('§5.4.7 convertTo', () => {
  const target = (text: string) => {
    const parsed = parseTargetUnit(text)
    if (!parsed) throw new Error(`not a target: ${text}`)
    return parsed
  }
  const rows: Array<[row: string, value: unknown, to: string, expected: string]> = [
    ['same kind', q(48, 'in'), 'cm', '121.92 cm'],
    ['temperature via kelvin', q(100, 'degF'), 'C', '37.7777777778 °C'],
    ['calendar to clock', q(1, 'year'), 'days', '!Calendar units: year and day'],
    ['fuel reciprocal', q(30, 'mpg'), 'L/100km', '7.84048611111 L/100km'],
    ['money to a currency', q(100, 'EUR'), 'USD', '108.695652174 USD'],
    ['rate to CUR/TIME', rate(150, 'EUR', 'day'), '$/day', '163.043478261 USD/day'],
    ['rate to /TIME', rate(25, 'USD', 'h'), '/day', '600 USD/day'],
    ['speed to /TIME', q(60, 'km/h'), '/min', '1 km/min'],
    ['plain number to a currency is tagged', 5, 'EUR', '5 EUR'],
    ['plain number to a unit', 5, 'cm', '!No unit to convert: 5 to cm'],
    ['plain number to a rate', 5, '/day', '!No unit to convert: 5 to /day'],
    ['different kinds', q(5, 'kg'), 'cm', '!Incompatible units: kg to cm'],
    ['a rate to a bare period', rate(25, 'USD', 'h'), 'week', '!Incompatible units: USD/h to week'],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(13)
  })
  it.each(rows)('%s', (_row, value, to, expected) => {
    expect(show(() => convertTo(value, target(to)))).toBe(expected)
  })
})
