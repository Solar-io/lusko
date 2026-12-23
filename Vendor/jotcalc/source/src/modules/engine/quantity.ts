import Decimal from 'decimal.js'
import type { Parser } from 'expr-eval-fork'
import { usdPerUnit } from './currencyRates'
import { formatNumber } from './format'
import { Percent, PERCENT_ARITHMETIC_ERROR } from './percent'
import {
  composeUnit,
  dimEquals,
  isClockTime,
  isEmptyDim,
  dimTimes,
  kindOf,
  scaleDim,
  moneyUnit,
  perUnit,
  SIGN_CODE,
  unitByKey,
  unitLabel,
} from './units'
import type { Target, Unit } from './units'

/**
 * Measurements as values the parser knows (ADR-20260930-018). `_q(48, "in")`
 * evaluates to a `Quantity`: an amount in its own unit (never SI), the unit,
 * and whether it was typed as it stands. JotCalc's parser has its operators
 * and functions replaced so arithmetic follows the rules of the design
 * (`docs/plans/UNIT_MATH_DESIGN.md` §5.4); anything else that meets a
 * Quantity refuses, because `valueOf()` throws.
 */

// Engine messages; lib/errorWording.ts words them for people (§9)
export const DIVIDE_BY_ZERO_ERROR = "Can't divide by zero"
export const MEASUREMENT_AS_NUMBER_ERROR = 'Measurement used as a plain number'
export const UNIT_MISMATCH_ERROR = 'Unit mismatch'
export const NEEDS_UNIT_ERROR = 'Needs a unit'
/** `12 ÷ 25 + 1 day`, `90 min + 5`: a plain number beside a time in a sum */
export const TIME_NEEDS_UNIT_ERROR = 'Time needs a unit'
export const CALENDAR_UNITS_ERROR = 'Calendar units'
export const TEMPERATURE_ARITHMETIC_ERROR = 'Temperature arithmetic'
export const NO_UNIT_FOR_ERROR = 'No unit for'
export const MONEY_ARITHMETIC_ERROR = 'Money arithmetic'
export const NUMBER_PER_UNIT_ERROR = 'Number divided by a unit'
export const NO_UNIT_TO_CONVERT_ERROR = 'No unit to convert'
export const MEASUREMENT_IN_FUNCTION_ERROR = 'Measurement in a function'
export const UNIT_POWER_ERROR = 'Unit power'
export const INCOMPATIBLE_UNITS_ERROR = 'Incompatible units'
export const ABSOLUTE_ZERO_ERROR = 'Below absolute zero'
/**
 * `diffDays(a, b) * 24`, `3 days × 24`: written for hours, but a day count
 * times 24 is still days, so it would show `240 days` (ADR-018 addendum,
 * Solar-io 2026-10-01). Hours come from `to h`.
 */
export const DAYS_TIMES_24_ERROR = 'Days times 24'
/** `diffDays(a, b) / 7`: written for weeks, but still days. Weeks come from `to weeks` (Solar-io 2026-10-01) */
export const DAYS_OVER_7_ERROR = 'Days divided by 7'
const NOT_FINITE_ERROR = 'Not a finite number'
/** `0 kg ? 1 : 2`, `5 kg and 1`, `not $5`: a measurement is never true or false (design R5) */
export const CONDITION_ERROR = 'Measurement as a condition'

export class Quantity {
  /** In `unit`, never SI */
  readonly amount: number
  readonly unit: Unit
  /** True only for a literal as typed, and names or brackets that pass one through */
  readonly typed: boolean
  constructor(amount: number, unit: Unit, typed = false) {
    this.amount = amount
    this.unit = unit
    this.typed = typed
  }
  /** A measurement never quietly becomes a bare number (`Math.sqrt`, an unanticipated operator) */
  valueOf(): never {
    throw new Error(MEASUREMENT_AS_NUMBER_ERROR)
  }
  toString(): string {
    return `${this.amount} ${this.unit.symbol}`
  }
}

export function isQuantity(value: unknown): value is Quantity {
  return value instanceof Quantity
}

const fail = (message: string): never => {
  throw new Error(message)
}

// ---------------------------------------------------------------------------
// The line being evaluated (§5.4.2)

let activeKeys: ReadonlySet<string> | null = null

/**
 * Run `fn` with the line's unit set: the unit keys its literals emit, its
 * conversion target and the units of the names it uses. A plain number takes
 * a measurement's unit only when that set has exactly one member. Evaluation
 * is synchronous, so a module-level value set and reset here is safe.
 */
export function runInLine<T>(unitKeys: ReadonlySet<string>, fn: () => T): T {
  const previous = activeKeys
  activeKeys = unitKeys
  try {
    return fn()
  } finally {
    activeKeys = previous
  }
}

// ---------------------------------------------------------------------------
// Units and factors

function requireUsd(code: string): Decimal {
  const usd = usdPerUnit(code)
  if (usd === undefined) throw new Error(`No exchange rate for ${code}`)
  return new Decimal(usd)
}

/** Base units per one `unit`; money through the rates at this moment */
function factorOf(unit: Unit): Decimal {
  if (unit.currency) return requireUsd(unit.currency)
  if (unit.per) return requireUsd(unit.per.currency).div(factorOf(unit.per.denom))
  return unit.factor
}

const isMoneyish = (q: Quantity) => q.unit.kind === 'money' || q.unit.kind === 'moneyRate' || q.unit.kind === 'price'
const isTemperature = (q: Quantity) => q.unit.kind === 'temperature'

function sameKind(a: Unit, b: Unit): boolean {
  return a.kind === b.kind && dimEquals(a.dim, b.dim)
}

/** The time group of a unit: calendar (month … century), clock, or none */
function timeGroup(unit: Unit): { group: 'calendar' | 'clock'; name: string } | null {
  if (unit.per) return timeGroup(unit.per.denom)
  if (unit.calendar) {
    const atom = Object.keys(unit.parts ?? { [unit.key]: 1 }).find((key) => unitByKey(key)?.calendar)
    return { group: 'calendar', name: unitByKey(atom ?? unit.key)?.symbol ?? unit.symbol }
  }
  if ((unit.dim.T ?? 0) !== 0) {
    const atom = Object.keys(unit.parts ?? {}).find((key) => unitByKey(key)?.kind === 'time')
    return { group: 'clock', name: unitByKey(atom ?? unit.key)?.symbol ?? unit.symbol }
  }
  return null
}

/** Months and years never meet days or hours (§6.12, ADR-20260930-020) */
function checkCalendar(a: Unit, b: Unit): void {
  const ga = timeGroup(a)
  const gb = timeGroup(b)
  if (!ga || !gb || ga.group === gb.group) return
  const [calendar, clock] = ga.group === 'calendar' ? [ga, gb] : [gb, ga]
  fail(`${CALENDAR_UNITS_ERROR}: ${calendar.name} and ${clock.name}`)
}

/** A reading colder than 0 K is no temperature: `-300 C to K` is refused */
export function checkAbsoluteZero(amount: number, unit: Unit): void {
  const kelvin = new Decimal(amount).plus(unit.offset ?? 0).mul(unit.factor)
  // A hair of float slack, so -273.15 °C itself is 0 K
  if (kelvin.lt(-1e-9)) fail(`${ABSOLUTE_ZERO_ERROR}: ${formatNumber(amount)} ${unit.symbol}`)
}

/** `amount` of `from` in `to`; the two must measure the same thing */
export function convertAmount(amount: number, from: Unit, to: Unit): number {
  if (from.key === to.key) return amount
  if (!sameKind(from, to)) fail(`${INCOMPATIBLE_UNITS_ERROR}: ${from.symbol} to ${to.symbol}`)
  checkCalendar(from, to)
  if (from.kind === 'temperature') {
    checkAbsoluteZero(amount, from)
    const kelvin = new Decimal(amount).plus(from.offset ?? 0).mul(from.factor)
    return kelvin.div(to.factor).minus(to.offset ?? 0).toNumber()
  }
  return new Decimal(amount).mul(factorOf(from)).div(factorOf(to)).toNumber()
}

/**
 * The unit two measurements of one kind combine in (§5.4.1): the larger one
 * (ties to the left); two currencies in USD; rates and prices by the longer
 * period or larger unit, in USD when their currencies differ.
 */
function combinedUnit(a: Unit, b: Unit): Unit {
  if (a.key === b.key) return a
  checkCalendar(a, b)
  if (a.currency && b.currency) return moneyUnit('USD') as Unit
  if (a.per && b.per) {
    const currency = a.per.currency === b.per.currency ? a.per.currency : 'USD'
    const denom = factorOf(b.per.denom).gt(factorOf(a.per.denom)) ? b.per.denom : a.per.denom
    return perUnit(currency, denom)
  }
  return factorOf(b).gt(factorOf(a)) ? b : a
}

const symbolOf = (value: unknown): string =>
  value instanceof Quantity ? value.unit.symbol : value instanceof Percent ? '%' : 'number'

function scale(q: Quantity, by: Decimal.Value): Quantity {
  return new Quantity(new Decimal(q.amount).mul(by).toNumber(), q.unit)
}

/** Unit keys as the error names them (`km, m`) */
function keyList(keys: Iterable<string>): string {
  return [...keys].map((key) => unitByKey(key)?.symbol ?? key).join(', ')
}

/**
 * A plain number beside `q` (§5.4.2): read as `q`'s unit only when the line
 * uses exactly that one unit, and the unit is one the row shows (a computed
 * clock time shows a composite, so a number beside it has no visible unit).
 * A temperature shifts by plain degrees in its own scale (§6.3).
 *
 * A time never takes a plain number, in `+ −`, comparisons, `min` / `max`
 * or `%` (ADR-20260930-018 addenda, QA rounds 2 and 3). The editor spaces a
 * typed `12/25 + 1 day` into `12 ÷ 25 + 1 day`, and reading 0.48 as days
 * showed `1 day 11 h 31 min`; `max(1 h, 2)` gave 2 h and `1 h > 30` gave 0.
 * Beside a time a number is too often a date, a count or a quotient for its
 * unit to be guessed. `2 h × 3` still scales.
 */
function assimilate(q: Quantity, n: number): number {
  if (isTemperature(q)) return n
  if (q.unit.kind === 'time') fail(`${TIME_NEEDS_UNIT_ERROR}: ${formatNumber(n)} (${unitLabel(q.unit.key, n)})`)
  const keys = activeKeys
  const visible = !(isClockTime(q.unit) && !q.typed)
  if (keys === null || keys.size !== 1 || !keys.has(q.unit.key) || !visible) {
    fail(`${NEEDS_UNIT_ERROR}: ${n} (${keyList(keys && keys.size > 0 ? keys : [q.unit.key])})`)
  }
  return n
}

function plainNumber(value: unknown, q: Quantity, op: string): number {
  if (typeof value === 'number') return value
  return fail(`${UNIT_MISMATCH_ERROR}: ${q.unit.symbol} ${op} ${symbolOf(value)}`)
}

// ---------------------------------------------------------------------------
// + and −

function addOrSubtract(a: unknown, b: unknown, op: '+' | '-'): unknown {
  const sign = op === '+' ? 1 : -1
  if (a instanceof Quantity && b instanceof Quantity) {
    if (isTemperature(a) || isTemperature(b)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} ${op} ${b.unit.symbol}`)
    if (!sameKind(a.unit, b.unit)) fail(`${UNIT_MISMATCH_ERROR}: ${a.unit.symbol} ${op} ${b.unit.symbol}`)
    const unit = combinedUnit(a.unit, b.unit)
    const left = new Decimal(convertAmount(a.amount, a.unit, unit))
    const right = new Decimal(convertAmount(b.amount, b.unit, unit)).mul(sign)
    return new Quantity(left.plus(right).toNumber(), unit)
  }
  if (a instanceof Quantity) {
    if (b instanceof Percent) {
      if (isTemperature(a)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} ${op} %`)
      return scale(a, new Decimal(1).plus(new Decimal(b.fraction).mul(sign)))
    }
    const n = assimilate(a, plainNumber(b, a, op))
    return new Quantity(new Decimal(a.amount).plus(new Decimal(n).mul(sign)).toNumber(), a.unit)
  }
  const q = b as Quantity
  if (a instanceof Percent) {
    if (isTemperature(q)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: % ${op} ${q.unit.symbol}`)
    if (op === '-') fail(PERCENT_ARITHMETIC_ERROR)
    return scale(q, new Decimal(1).plus(a.fraction))
  }
  if (isTemperature(q) && op === '-') fail(`${TEMPERATURE_ARITHMETIC_ERROR}: number - ${q.unit.symbol}`)
  const n = assimilate(q, plainNumber(a, q, op))
  return new Quantity(new Decimal(n).plus(new Decimal(q.amount).mul(sign)).toNumber(), q.unit)
}

// ---------------------------------------------------------------------------
// × and ÷ of two measurements (§5.4.4)

/** The atoms of a unit: `km/h` → { km: 1, h: -1 }, `km` → { km: 1 } */
function atomsOf(unit: Unit, power = 1): Record<string, number> {
  const out: Record<string, number> = {}
  for (const [key, exp] of Object.entries(unit.parts ?? { [unit.key]: 1 })) out[key] = exp * power
  return out
}

/**
 * Compose `a × b` (sign 1) or `a ÷ b` (sign −1) for measurements that are
 * not money or temperatures: like atoms fold into the larger one, and the
 * result must be a known kind (or a plain number).
 */
function compose(amount: Decimal, parts: Record<string, number>, describe: string): unknown {
  // Fold atoms of one kind into the largest of them (`km × m` → km²)
  const byKind = new Map<string, string[]>()
  for (const key of Object.keys(parts)) {
    const atom = unitByKey(key)
    if (!atom) return fail(`${NO_UNIT_FOR_ERROR} ${describe}`)
    const group = byKind.get(atom.kind) ?? []
    group.push(key)
    byKind.set(atom.kind, group)
  }
  // A month never meets anything that carries clock time
  const keys = Object.keys(parts).filter((key) => parts[key] !== 0)
  const calendarKey = keys.find((key) => unitByKey(key)?.calendar)
  const clockKey = keys.find((key) => !unitByKey(key)?.calendar && (unitByKey(key)?.dim.T ?? 0) !== 0)
  if (calendarKey && clockKey) {
    fail(`${CALENDAR_UNITS_ERROR}: ${unitByKey(calendarKey)?.symbol} and ${unitByKey(clockKey)?.symbol}`)
  }
  for (const group of byKind.values()) {
    const live = group.filter((key) => parts[key] !== 0)
    if (live.length < 2) continue
    let target = live[0]
    for (const key of live) if (factorOf(unitByKey(key) as Unit).gt(factorOf(unitByKey(target) as Unit))) target = key
    for (const key of live) {
      if (key === target) continue
      const ratio = factorOf(unitByKey(key) as Unit).div(factorOf(unitByKey(target) as Unit))
      amount = amount.mul(ratio.pow(parts[key]))
      parts[target] += parts[key]
      parts[key] = 0
    }
  }
  const live: Record<string, number> = {}
  let dim = {}
  let base = amount
  for (const [key, exp] of Object.entries(parts)) {
    if (exp === 0) continue
    live[key] = exp
    const atom = unitByKey(key) as Unit
    dim = dimTimes(dim, scaleDim(atom.dim, exp))
    base = base.mul(factorOf(atom).pow(exp))
  }
  if (Object.keys(live).length === 0) return amount.toNumber()
  // Atoms of different kinds that cancel (`kWh / J`): a plain number
  if (isEmptyDim(dim)) return base.toNumber()
  const unit = composeUnit(live)
  if (unit === null) return fail(`${NO_UNIT_FOR_ERROR} ${describe}`)
  return new Quantity(amount.toNumber(), unit)
}

function multiplyQuantities(a: Quantity, b: Quantity): unknown {
  if (isTemperature(a) || isTemperature(b)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} × ${b.unit.symbol}`)
  const moneyA = isMoneyish(a)
  const moneyB = isMoneyish(b)
  if (moneyA && moneyB) fail(`${MONEY_ARITHMETIC_ERROR}: ${a.unit.symbol} × ${b.unit.symbol}`)
  if (moneyA || moneyB) {
    const [money, other] = moneyA ? [a, b] : [b, a]
    if (money.unit.per) {
      // A rate or price times what it is per: the other operand in the rate's unit
      const { currency, denom } = money.unit.per
      if (!sameKind(other.unit, denom)) fail(`${MONEY_ARITHMETIC_ERROR}: ${money.unit.symbol} × ${other.unit.symbol}`)
      const count = convertAmount(other.amount, other.unit, denom)
      return new Quantity(new Decimal(money.amount).mul(count).toNumber(), moneyUnit(currency) as Unit)
    }
    // Implicit "per" (§5.4.5): plain money times a TYPED time is per one of its unit
    if (other.unit.kind === 'time') {
      if (!other.typed) fail(`${MONEY_ARITHMETIC_ERROR}: ${money.unit.symbol} × computed time`)
      return new Quantity(new Decimal(money.amount).mul(other.amount).toNumber(), money.unit)
    }
    return fail(`${MONEY_ARITHMETIC_ERROR}: ${money.unit.symbol} × ${other.unit.symbol}`)
  }
  const parts = atomsOf(a.unit)
  for (const [key, exp] of Object.entries(atomsOf(b.unit))) parts[key] = (parts[key] ?? 0) + exp
  return compose(new Decimal(a.amount).mul(b.amount), parts, `${a.unit.symbol}·${b.unit.symbol}`)
}

function divideQuantities(a: Quantity, b: Quantity): unknown {
  if (isTemperature(a) || isTemperature(b)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} / ${b.unit.symbol}`)
  if (b.amount === 0) fail(DIVIDE_BY_ZERO_ERROR)
  // Same kind: a plain number, the right converted into the left's unit
  if (sameKind(a.unit, b.unit)) {
    return new Decimal(a.amount).div(convertAmount(b.amount, b.unit, a.unit)).toNumber()
  }
  if (a.unit.kind === 'money') {
    const currency = a.unit.currency as string
    if (b.unit.per) {
      // Money ÷ rate is a time; money ÷ price is an amount of what it is priced per
      const inRateCurrency = convertAmount(a.amount, a.unit, moneyUnit(b.unit.per.currency) as Unit)
      return new Quantity(new Decimal(inRateCurrency).div(b.amount).toNumber(), b.unit.per.denom)
    }
    if (!isMoneyish(b)) {
      // Money ÷ time is a rate; money ÷ any other measurement is a price (Solar-io, N2)
      const unit = perUnit(currency, b.unit)
      if (kindOf(unit.dim) === null) fail(`${MONEY_ARITHMETIC_ERROR}: ${a.unit.symbol} / ${b.unit.symbol}`)
      return new Quantity(new Decimal(a.amount).div(b.amount).toNumber(), unit)
    }
  }
  if (isMoneyish(a) || isMoneyish(b)) fail(`${MONEY_ARITHMETIC_ERROR}: ${a.unit.symbol} / ${b.unit.symbol}`)
  const parts = atomsOf(a.unit)
  for (const [key, exp] of Object.entries(atomsOf(b.unit))) parts[key] = (parts[key] ?? 0) - exp
  return compose(new Decimal(a.amount).div(b.amount), parts, `${a.unit.symbol}/${b.unit.symbol}`)
}

// ---------------------------------------------------------------------------
// Conversion (§5.4.7)

const isFuel = (unit: Unit) => unit.kind === 'fuelEconomy' || unit.kind === 'fuelConsumption'

/** `X to U` applied to the whole result of a line */
export function convertTo(value: unknown, target: Target): Quantity {
  if (!(value instanceof Quantity)) {
    const n = value instanceof Percent ? value.fraction : value
    if (typeof n !== 'number') return fail(`${INCOMPATIBLE_UNITS_ERROR}: ${String(n)} to ${targetText(target)}`)
    // A bare number converted to a currency is tagged (ADR-001): `5 in EUR`
    if (target.type === 'currency') return new Quantity(n, moneyUnit(target.code) as Unit)
    return fail(`${NO_UNIT_TO_CONVERT_ERROR}: ${formatNumber(n)} to ${targetText(target)}`)
  }
  const q = value
  if (target.type === 'currency') {
    const unit = moneyUnit(target.code) as Unit
    if (q.unit.kind !== 'money') fail(`${INCOMPATIBLE_UNITS_ERROR}: ${q.unit.symbol} to ${target.code}`)
    return new Quantity(convertAmount(q.amount, q.unit, unit), unit)
  }
  if (target.type === 'unit') {
    const unit = target.unit
    if (isFuel(q.unit) && isFuel(unit) && q.unit.kind !== unit.kind) {
      // Fuel economy and consumption are reciprocal: 30 mpg is 7.84 L/100km
      if (q.amount === 0) fail(DIVIDE_BY_ZERO_ERROR)
      return new Quantity(new Decimal(1).div(new Decimal(q.amount).mul(q.unit.factor).mul(unit.factor)).toNumber(), unit)
    }
    return new Quantity(convertAmount(q.amount, q.unit, unit), unit)
  }
  // A rate or price to `CUR/UNIT` or `/UNIT`
  let unit: Unit | null = null
  if (q.unit.per) {
    unit = perUnit(target.currency ?? q.unit.per.currency, target.denom)
  } else if (target.currency === undefined && q.unit.parts && Object.values(q.unit.parts).some((exp) => exp < 0)) {
    // `60 km/h to /min`: keep the numerator, change what it is per
    const parts: Record<string, number> = {}
    for (const [key, exp] of Object.entries(q.unit.parts)) if (exp > 0) parts[key] = exp
    for (const [key, exp] of Object.entries(atomsOf(target.denom))) parts[key] = (parts[key] ?? 0) - exp
    unit = composeUnit(parts)
  }
  if (unit === null || !dimEquals(unit.dim, q.unit.dim)) {
    return fail(`${INCOMPATIBLE_UNITS_ERROR}: ${q.unit.symbol} to ${targetText(target)}`)
  }
  return new Quantity(convertAmount(q.amount, q.unit, unit), unit)
}

function targetText(target: Target): string {
  if (target.type === 'currency') return target.code
  if (target.type === 'unit') return target.unit.symbol
  return target.text
}

// ---------------------------------------------------------------------------
// The parser's operators and functions

type Operator = (...args: unknown[]) => unknown
type Ops = {
  binaryOps: Record<string, Operator>
  unaryOps: Record<string, Operator>
  functions: Record<string, Operator>
}

/** Operators and functions that know measurements; every other one refuses them */
const QUANTITY_AWARE: ReadonlySet<string> = new Set([
  '+', '-', '*', '/', '%', '^', '==', '!=', '>', '<', '>=', '<=', 'and', 'or', '=',
  'round', 'floor', 'ceil', 'trunc', 'abs', 'sin', 'cos', 'tan',
  'min', 'max', 'roundTo', 'if', '_q', '_cur', '_truth', 'not',
])

function compare(a: unknown, b: unknown, op: string, test: (cmp: number) => boolean): boolean {
  let left: Quantity
  let right: Quantity
  if (a instanceof Quantity && b instanceof Quantity) {
    if (!sameKind(a.unit, b.unit)) fail(`${UNIT_MISMATCH_ERROR}: ${a.unit.symbol} vs ${b.unit.symbol}`)
    left = a
    right = b
  } else if (a instanceof Quantity) {
    left = a
    right = new Quantity(assimilate(a, plainNumber(b, a, op)), a.unit)
  } else {
    right = b as Quantity
    left = new Quantity(assimilate(right, plainNumber(a, right, op)), right.unit)
  }
  if (isTemperature(left)) checkAbsoluteZero(left.amount, left.unit)
  const rightAmount = new Decimal(convertAmount(right.amount, right.unit, left.unit))
  return test(new Decimal(left.amount).cmp(rightAmount))
}

/** min / max over measurements of one kind: the winning operand, unchanged */
function extreme(args: unknown[], wantMax: boolean): Quantity {
  const list = args.length === 1 && Array.isArray(args[0]) ? (args[0] as unknown[]) : args
  const reference = list.find((item): item is Quantity => item instanceof Quantity) as Quantity
  let best: Quantity | null = null
  for (const item of list) {
    let q: Quantity
    if (item instanceof Quantity) {
      if (!sameKind(item.unit, reference.unit)) fail(`${UNIT_MISMATCH_ERROR}: ${reference.unit.symbol} vs ${item.unit.symbol}`)
      q = item
    } else {
      q = new Quantity(assimilate(reference, plainNumber(item, reference, 'vs')), reference.unit)
    }
    if (best === null) {
      best = q
      continue
    }
    const cmp = new Decimal(convertAmount(q.amount, q.unit, best.unit)).cmp(best.amount)
    if (wantMax ? cmp > 0 : cmp < 0) best = q
  }
  return best as Quantity
}

/**
 * Install the measurement rules on a parser, after its Percent overrides:
 * each operator handles a Quantity and hands everything else to the
 * operator it replaces. Every remaining operator and function refuses a
 * Quantity with `Measurement in a function: name`.
 */
export function installQuantityOps(parser: Parser): void {
  const ops = parser as unknown as Ops
  const bin = { ...ops.binaryOps }
  const un = { ...ops.unaryOps }
  const fn = { ...ops.functions }
  const either = (a: unknown, b: unknown) => a instanceof Quantity || b instanceof Quantity

  ops.binaryOps['+'] = (a, b) => (either(a, b) ? addOrSubtract(a, b, '+') : bin['+'](a, b))
  ops.binaryOps['-'] = (a, b) => (either(a, b) ? addOrSubtract(a, b, '-') : bin['-'](a, b))
  ops.binaryOps['*'] = (a, b) => {
    if (!either(a, b)) return bin['*'](a, b)
    if (a instanceof Quantity && b instanceof Quantity) return multiplyQuantities(a, b)
    const [q, other] = a instanceof Quantity ? [a, b] : [b as Quantity, a]
    if (isTemperature(q)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${q.unit.symbol} × ${symbolOf(other)}`)
    if (other instanceof Percent) return scale(q, other.fraction)
    const by = plainNumber(other, q, '×')
    if (by === 24 && q.unit.key === 'day') fail(`${DAYS_TIMES_24_ERROR}: ${formatNumber(q.amount)} ${unitLabel(q.unit.key, q.amount)} × 24`)
    return scale(q, by)
  }
  ops.binaryOps['/'] = (a, b) => {
    if (!either(a, b)) return bin['/'](a, b)
    if (a instanceof Quantity && b instanceof Quantity) return divideQuantities(a, b)
    if (a instanceof Quantity) {
      if (isTemperature(a)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} / ${symbolOf(b)}`)
      const by = b instanceof Percent ? b.fraction : plainNumber(b, a, '/')
      if (by === 0) fail(DIVIDE_BY_ZERO_ERROR)
      if (by === 7 && !(b instanceof Percent) && a.unit.key === 'day') {
        fail(`${DAYS_OVER_7_ERROR}: ${formatNumber(a.amount)} ${unitLabel(a.unit.key, a.amount)} / 7`)
      }
      return new Quantity(new Decimal(a.amount).div(by).toNumber(), a.unit)
    }
    const q = b as Quantity
    if (isMoneyish(q)) fail(`${MONEY_ARITHMETIC_ERROR}: number / ${q.unit.symbol}`)
    if (isTemperature(q)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: number / ${q.unit.symbol}`)
    return fail(`${NUMBER_PER_UNIT_ERROR}: ${typeof a === 'number' ? formatNumber(a) : symbolOf(a)} / ${q.unit.symbol}`)
  }
  ops.binaryOps['%'] = (a, b) => {
    if (!either(a, b)) return bin['%'](a, b)
    if (!(a instanceof Quantity)) return fail(`${UNIT_MISMATCH_ERROR}: ${symbolOf(a)} % ${symbolOf(b)}`)
    if (isTemperature(a)) fail(`${TEMPERATURE_ARITHMETIC_ERROR}: ${a.unit.symbol} % ${symbolOf(b)}`)
    if (b instanceof Quantity) {
      if (!sameKind(a.unit, b.unit)) fail(`${UNIT_MISMATCH_ERROR}: ${a.unit.symbol} % ${b.unit.symbol}`)
      const unit = combinedUnit(a.unit, b.unit)
      const divisor = new Decimal(convertAmount(b.amount, b.unit, unit))
      if (divisor.isZero()) fail(DIVIDE_BY_ZERO_ERROR)
      return new Quantity(new Decimal(convertAmount(a.amount, a.unit, unit)).mod(divisor).toNumber(), unit)
    }
    const n = assimilate(a, plainNumber(b, a, '%'))
    if (n === 0) fail(DIVIDE_BY_ZERO_ERROR)
    return new Quantity(new Decimal(a.amount).mod(n).toNumber(), a.unit)
  }
  ops.binaryOps['^'] = (a, b) => {
    if (!either(a, b)) return bin['^'](a, b)
    if (!(a instanceof Quantity)) return fail(`${UNIT_POWER_ERROR}: ${symbolOf(a)}^${symbolOf(b)}`)
    const exp = typeof b === 'number' ? b : NaN
    if (isTemperature(a) || isMoneyish(a) || ![1, 2, 3].includes(exp)) {
      return fail(`${UNIT_POWER_ERROR}: ${a.unit.symbol}^${typeof b === 'number' ? b : symbolOf(b)}`)
    }
    if (exp === 1) return a
    return compose(new Decimal(a.amount).pow(exp), atomsOf(a.unit, exp), `${a.unit.symbol}^${exp}`)
  }
  const comparison = (op: string, test: (cmp: number) => boolean) => {
    ops.binaryOps[op] = (a, b) => (either(a, b) ? compare(a, b, op, test) : bin[op](a, b))
  }
  comparison('==', (cmp) => cmp === 0)
  comparison('!=', (cmp) => cmp !== 0)
  comparison('>', (cmp) => cmp > 0)
  comparison('<', (cmp) => cmp < 0)
  comparison('>=', (cmp) => cmp >= 0)
  comparison('<=', (cmp) => cmp <= 0)

  ops.unaryOps['-'] = (a) => (a instanceof Quantity ? new Quantity(-a.amount, a.unit, a.typed) : un['-'](a))
  ops.unaryOps['+'] = (a) => (a instanceof Quantity ? a : un['+'](a))
  for (const name of ['round', 'floor', 'ceil', 'trunc']) {
    ops.unaryOps[name] = (a) => (a instanceof Quantity ? new Quantity(un[name](a.amount) as number, a.unit) : un[name](a))
  }
  ops.unaryOps.abs = (a) => {
    if (!(a instanceof Quantity)) return un.abs(a)
    if (isTemperature(a)) fail(`${MEASUREMENT_IN_FUNCTION_ERROR}: abs`)
    return new Quantity(Math.abs(a.amount), a.unit)
  }
  for (const name of ['sin', 'cos', 'tan']) {
    ops.unaryOps[name] = (a) => {
      if (!(a instanceof Quantity)) return un[name](a)
      if (a.unit.kind !== 'angle') fail(`${MEASUREMENT_IN_FUNCTION_ERROR}: ${name}`)
      return un[name](convertAmount(a.amount, a.unit, unitByKey('rad') as Unit))
    }
  }
  ops.functions.roundTo = (value, places) => {
    if (places instanceof Quantity) fail(`${MEASUREMENT_IN_FUNCTION_ERROR}: roundTo`)
    if (!(value instanceof Quantity)) return fn.roundTo(value, places)
    return new Quantity(fn.roundTo(value.amount, places) as number, value.unit)
  }
  ops.functions.min = (...args) => (args.flat().some((x) => x instanceof Quantity) ? extreme(args, false) : fn.min(...args))
  ops.functions.max = (...args) => (args.flat().some((x) => x instanceof Quantity) ? extreme(args, true) : fn.max(...args))
  // `if(c, a, b)` tests c like `?:` does (see `truth`)
  ops.functions.if = (condition, yes, no) => fn.if(truth(condition), yes, no)
  ops.functions._q = (amount, key) => {
    if (typeof amount !== 'number' || !Number.isFinite(amount)) fail(NOT_FINITE_ERROR)
    const unit = unitByKey(String(key))
    if (!unit) return fail(`Unknown unit ${String(key)}`)
    return new Quantity(amount as number, unit, true)
  }
  ops.functions._cur = (code, value) => {
    const unit = moneyUnit(String(code)) as Unit
    if (typeof value === 'number') return new Quantity(value, unit)
    if (value instanceof Quantity && value.unit.key === unit.key) return value
    const sign = Object.entries(SIGN_CODE).find(([, iso]) => iso === code)?.[0] ?? code
    return fail(`${MONEY_ARITHMETIC_ERROR}: ${sign} before ${symbolOf(value)}`)
  }

  // `?:`, `and`, `or` and `not` (design R5). expr-eval tests the condition
  // with JavaScript truthiness, where every object is true: `0 kg ? 1 : 2`
  // was 1 and `0% ? 1 : 2` was 1. `guardConditions` puts `_truth` in front
  // of every condition. A measurement is refused rather than read by its
  // amount: whether it is "zero" depends on the unit's zero (0 °F is not
  // 0 °C), and a quantity used as a yes/no is a sign of a mistyped line;
  // comparing it (`5 kg > 0 kg`) gives the yes/no. A percent is its
  // fraction, as everywhere else a percent is used as a number (ADR-008).
  ops.unaryOps._truth = (value) => truth(value)
  ops.unaryOps.not = (value) => !truth(value)

  // Everything else refuses a measurement, by name
  const guard = (table: Record<string, Operator>) => {
    for (const [name, original] of Object.entries(table)) {
      if (QUANTITY_AWARE.has(name) || typeof original !== 'function') continue
      table[name] = (...args: unknown[]) => {
        if (args.some((arg) => arg instanceof Quantity || (Array.isArray(arg) && arg.some((x) => x instanceof Quantity)))) {
          fail(`${MEASUREMENT_IN_FUNCTION_ERROR}: ${name}`)
        }
        return original(...args)
      }
    }
  }
  guard(ops.unaryOps)
  guard(ops.functions)
  guard(ops.binaryOps)
}

/** A condition's truth: a measurement refuses, a percent is its fraction */
function truth(value: unknown): unknown {
  if (value instanceof Quantity) fail(`${CONDITION_ERROR}: ${value.unit.symbol}`)
  if (value instanceof Percent) return value.fraction
  return value
}

type Instruction = { type: string; value: unknown }
const truthInstruction = (): Instruction => ({ type: 'IOP1', value: '_truth' })

/**
 * Put `_truth` in front of every condition of a parsed expression: the test
 * of `?:`, both sides of `and` / `or`. expr-eval evaluates these inline
 * (they cannot be overridden like the other operators), so the parsed
 * instructions are rewritten instead, once per parse.
 */
export function guardConditions<T extends { tokens: Instruction[] }>(expression: T): T {
  expression.tokens = guardTokens(expression.tokens)
  return expression
}

function guardTokens(tokens: Instruction[]): Instruction[] {
  const out: Instruction[] = []
  for (const token of tokens) {
    if (token.type === 'IEXPR' && Array.isArray(token.value)) {
      out.push({ type: token.type, value: guardTokens(token.value as Instruction[]) })
      continue
    }
    if (token.type === 'IOP3' && token.value === '?' && out.length >= 3) {
      // condition, IEXPR(yes), IEXPR(no), ?: test the condition
      out.splice(out.length - 2, 0, truthInstruction())
    } else if (token.type === 'IOP2' && (token.value === 'and' || token.value === 'or') && out.length >= 2) {
      // left, IEXPR(right), and/or: test both sides
      const right = out[out.length - 1]
      if (right.type === 'IEXPR' && Array.isArray(right.value)) (right.value as Instruction[]).push(truthInstruction())
      out.splice(out.length - 1, 0, truthInstruction())
    }
    out.push(token)
  }
  return out
}

/** The USD value of a money amount, rate or price at today's rates (`LineResult.value`) */
export function usdValue(q: Quantity): number {
  return new Decimal(q.amount).mul(requireUsd(q.unit.currency ?? q.unit.per?.currency ?? 'USD')).toNumber()
}
