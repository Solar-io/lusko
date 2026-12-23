import Decimal from 'decimal.js'
import { Parser } from 'expr-eval-fork'
import { DateTime } from 'luxon'
import type { EngineResponse, LineKind, LineResult, LineType } from './types'
import { isFiat } from './currencyRates'
import { DATE_ARITHMETIC_ERROR, INVALID_DATE_ERROR, prepassDates, usesDateAsNumber } from './datePrepass'
import { resolveCallCommas } from './callCommas'
import { formatCurrency, formatMeasurement, formatNumber, roundFiat, roundMeasurement } from './format'
import { Percent, PERCENT_ARITHMETIC_ERROR } from './percent'
import { checkAbsoluteZero, convertTo, DIVIDE_BY_ZERO_ERROR, guardConditions, installQuantityOps, Quantity, runInLine, TIME_NEEDS_UNIT_ERROR, usdValue } from './quantity'
import { quantify, splitTarget } from './quantify'
import { currencyCode, formatTime, isClockTime, resolveUnit, TIME_KEY, timeTotalSeconds, unitByKey, unitLabel } from './units'
import type { Unit } from './units'

export { AMBIGUOUS_COMMA_ERROR } from './callCommas'
export { formatApproximate, formatCurrency, formatNumber, needsScientific, roundFiat, roundMeasurement } from './format'
export { PERCENT_ARITHMETIC_ERROR } from './percent'
export { DIVIDE_BY_ZERO_ERROR } from './quantity'

const parser = new Parser()

const SI_SUFFIXES: Record<string, number> = {
  k: 1_000,
  K: 1_000,
  M: 1_000_000,
  G: 1_000_000_000,
}

/**
 * `10M`, `92k`, `300K`, `5G`: a scale glued to a number. Only `k K M G`:
 * `3m` is metres and `5g` grams (audit #6), and a spaced `300 K` is kelvin.
 */
function applySISuffix(token: string): string {
  return token.replace(/(?<![\w.])(\d+(?:\.\d+)?)([kKMG])\b/g, (_, num, suffix) => {
    return new Decimal(num).mul(SI_SUFFIXES[suffix]).toString()
  })
}

/**
 * `1,000` → `1000`. A unit may be glued on: the editor groups every number of
 * four or more digits, so `1000kb` arrives as `1,000kb` and `1500g` as
 * `1,500g`; a group ends at the next non-digit, not at a word boundary.
 */
function stripThousandSeparators(token: string): string {
  return token.replace(/(\d),(?=\d{3}(?!\d))/g, '$1')
}

/** A percent as typed: `20%`, `7.5%`, `.5%` (not the `2%` inside `line2%`) */
const PERCENT_LITERAL = String.raw`(?<![\w.])(?:\d+(?:\.\d+)?|\.\d+)%`

function escapeRegExp(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}

/** One percent term: a literal, or a variable or `lineN` that holds a percent */
function percentTerm(percentNames: ReadonlySet<string>): string {
  const names = [...percentNames]
    .sort((a, b) => b.length - a.length)
    .map((name) => String.raw`(?<![\w$.])${escapeRegExp(name)}(?![\w$])`)
  return `(?:${[PERCENT_LITERAL, ...names].join('|')})`
}

/** The expression with redundant outer brackets removed: `((20%))` → `20%` */
function unwrapBrackets(expr: string): string {
  let text = expr.trim()
  while (text.startsWith('(') && text.endsWith(')') && groupStart(text, text.length - 1) === 1) {
    text = text.slice(1, -1).trim()
  }
  return text
}

/**
 * True when the expression is only percents added or taken from each other
 * (`20%`, `vat`, `-5%`, `vat + 5%`): its result is a percent, shown as one.
 */
function isPercentOnly(expr: string, percentNames: ReadonlySet<string>): boolean {
  const term = percentTerm(percentNames)
  return new RegExp(String.raw`^-?\s*${term}(?:\s*[+-]\s*${term})*$`).test(unwrapBrackets(expr))
}

/**
 * Start of the operand group that ends at `end`: just after the `(` or `,`
 * that opens it at the same bracket depth, or 0.
 */
function groupStart(expr: string, end: number): number {
  let depth = 0
  for (let i = end - 1; i >= 0; i -= 1) {
    const ch = expr[i]
    if (ch === ')') depth += 1
    else if (ch === '(') {
      if (depth === 0) return i + 1
      depth -= 1
    } else if (ch === ',' && depth === 0) return i + 1
  }
  return 0
}

/** What `P of X`, `P off X` and `P on X` multiply X by */
const PERCENT_WORD_FACTOR: Record<string, (percent: string) => string> = {
  of: (percent) => percent,
  off: (percent) => `percentOff(${percent})`,
  on: (percent) => `percentOn(${percent})`,
}
const PERCENT_WORD = String.raw`([Oo][Ff][Ff]?|[Oo][Nn])\b`

/**
 * `P of X` is P × X, `P off X` is X less P, `P on X` is X plus P
 * (ADR-20260930-010): `20% of 50` is 10, `20% off 50` is 40, `20% on 50` is
 * 60. P is a percent term or a bracketed group of only percents
 * (`(5% + 15%) off 200`). The word binds like `×`, so `20% of 100 + 5` is 25
 * and `10 + 20% off 50` is 50. After anything else the word is left alone
 * and the line fails as it always did (`3 of 4`).
 */
function applyPercentWords(expr: string, percentNames: ReadonlySet<string>): string {
  const factor = (percent: string, word: string) => `${PERCENT_WORD_FACTOR[word.toLowerCase()](percent)} *`
  let out = expr.replace(
    new RegExp(String.raw`(${percentTerm(percentNames)})\s*${PERCENT_WORD}`, 'g'),
    (_match: string, percent: string, word: string) => factor(percent, word),
  )
  // `(5% + 15%) off 200`: the bracketed group is the percent
  const afterGroup = new RegExp(String.raw`\)\s*${PERCENT_WORD}`, 'g')
  for (let guard = 0; guard < 64; guard += 1) {
    let rewritten: string | null = null
    for (const match of out.matchAll(afterGroup)) {
      const close = match.index ?? 0
      const start = groupStart(out, close)
      if (out[start - 1] !== '(' || !isPercentOnly(out.slice(start, close), percentNames)) continue
      const group = out.slice(start - 1, close + 1)
      rewritten = `${out.slice(0, start - 1)}${factor(group, match[1])}${out.slice(close + match[0].length)}`
      break
    }
    if (rewritten === null) return out
    out = rewritten
  }
  return out
}

/** `20%` → `_percent(20)`, which evaluates to a Percent (see below) */
function replacePercentages(token: string): string {
  return token.replace(new RegExp(String.raw`(?<![\w.])(\d+(?:\.\d+)?|\.\d+)%`, 'g'), (_, num) => `_percent(${num})`)
}

/** Unicode operators (the editor's `−`, `×`, `÷`, and pasted dashes) as ASCII */
function asciiOperators(expr: string): string {
  return expr
    .replace(/−/g, '-') // MINUS SIGN (−)
    .replace(/–/g, '-') // EN DASH (–)
    .replace(/—/g, '-') // EM DASH (—)
    .replace(/×/g, '*') // MULTIPLICATION SIGN (×)
    .replace(/÷/g, '/') // DIVISION SIGN (÷)
    .replace(/⁄/g, '/') // FRACTION SLASH (⁄)
}

/** The engine's message for a number literal a double cannot hold exactly */
export const TOO_MANY_DIGITS_ERROR = 'Too many digits to calculate exactly'
/** Significant digits a number literal may have: every 15-digit decimal survives a double */
const MAX_LITERAL_DIGITS = 15
/** A number literal, with its e-notation exponent if it has one (not inside a word) */
const NUMBER_LITERAL_RE = /(?<![\w.])(\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/g

/**
 * Refuse a number literal with more than 15 significant digits (QA round 3):
 * a double keeps about 15.9, so `12345678901234567890` became
 * 12,345,678,901,234,567,000 and `9007199254740993` read …992, silently.
 * Leading zeros and trailing zeros do not count (`1000000000000000000000`
 * is exact), and the exponent of e-notation does not count (`1e300`).
 * Text in double quotes is not a number.
 */
function refuseLongLiterals(expr: string): void {
  const outside = expr.replace(/"[^"]*(?:"|$)/g, (string) => ' '.repeat(string.length))
  for (const [literal, mantissa] of outside.matchAll(NUMBER_LITERAL_RE)) {
    const digits = mantissa.replace('.', '').replace(/^0+/, '').replace(/0+$/, '')
    if (digits.length > MAX_LITERAL_DIGITS) throw new Error(`${TOO_MANY_DIGITS_ERROR}: ${literal}`)
  }
}

/**
 * Numbers and percents as the parser reads them: call commas
 * (ADR-20260930-011), thousands separators, glued SI scales, percent words
 * and literals. Units and currencies are left for `quantify`.
 *
 * @param percentNames variables and `lineN` that hold a percent
 */
function normalizeExpression(expr: string, percentNames: ReadonlySet<string> = new Set()): string {
  let normalized = resolveCallCommas(expr, functionArity)
  normalized = stripThousandSeparators(normalized)
  refuseLongLiterals(normalized)
  normalized = applySISuffix(normalized)
  normalized = applyPercentWords(normalized, percentNames)
  return replacePercentages(normalized)
}

const TRANSFER_RE =
  /^\s*(\d[\d,]*(?:\.\d+)?)\s*([A-Za-z]+)\s+at\s+(\d[\d,]*(?:\.\d+)?)\s*([A-Za-z]+(?:\s*\/\s*[A-Za-z]+)?)\s*$/i

/**
 * `500 GB at 100 Mbps`: how long the transfer takes, as a computed time
 * (ADR-20260930-025). The whole expression must be the transfer, and the
 * size and speed read through the unit table, so `100 gb at 50 mbps` is
 * gigabytes at megabits (Q1). Null when the line is not one.
 */
function parseDataTransfer(expr: string): Quantity | null {
  const match = expr.match(TRANSFER_RE)
  if (!match) return null
  const size = resolveUnit(match[2])
  const speed = resolveUnit(match[4])
  if (!size || size.kind !== 'data' || !speed || speed.kind !== 'dataRate') return null
  const bits = new Decimal(match[1].replace(/,/g, '')).mul(size.factor)
  const bitsPerSecond = new Decimal(match[3].replace(/,/g, '')).mul(speed.factor)
  if (bitsPerSecond.isZero()) throw new Error(DIVIDE_BY_ZERO_ERROR)
  return new Quantity(bits.div(bitsPerSecond).toNumber(), unitByKey('s') as Unit)
}

function detectType(raw: string): LineType {
  if (!raw.trim()) return 'empty'
  if (raw.trim().startsWith('//')) return 'comment'
  if (raw.trim().startsWith('#')) return 'heading'
  if (raw.trim().endsWith(':')) return 'label'
  return 'calc'
}

function registerDateTimeFunctions(parserRef: Parser) {
  parserRef.functions.date = (input: string, zone = 'local') => {
    const parsed = DateTime.fromISO(input, { zone })
    // `date("2026-02-30")` is not a day: refuse it rather than show a blank or NaN
    if (!parsed.isValid) throw new Error(`${INVALID_DATE_ERROR}: ${input}`)
    return parsed.toMillis()
  }
  parserRef.functions.today = (zone = 'local') =>
    DateTime.now().setZone(zone).startOf('day').toMillis()
  parserRef.functions.now = (zone = 'local') => DateTime.now().setZone(zone).toMillis()
  parserRef.functions.addDays = (millis: number, days: number) =>
    DateTime.fromMillis(millis).plus({ days }).toMillis()
  // Calendar steps: luxon keeps the day of the month and clamps it to the
  // month's last day (Jan 31 + 1 month = Feb 28)
  parserRef.functions.addMonths = (millis: number, months: number) =>
    DateTime.fromMillis(millis).plus({ months }).toMillis()
  parserRef.functions.addYears = (millis: number, years: number) =>
    DateTime.fromMillis(millis).plus({ years }).toMillis()
  parserRef.functions.addHours = (millis: number, hours: number) =>
    DateTime.fromMillis(millis).plus({ hours }).toMillis()
  parserRef.functions.diffDays = (startMillis: number, endMillis: number) =>
    DateTime.fromMillis(endMillis).diff(DateTime.fromMillis(startMillis), 'days').days
  parserRef.functions.tz = (millis: number, zone: string) =>
    DateTime.fromMillis(millis).setZone(zone).toMillis()
}

registerDateTimeFunctions(parser)

/** A line that is not a calculation; lib/errorWording.ts reads "parse error" as "JotCalc can't read this line" */
export const UNREADABLE_LINE_ERROR = 'parse error: not a calculation'
/** Any other line whose result is ∞ or NaN (`2^5000`, `sqrt(-1)`) */
export const NOT_A_NUMBER_ERROR = 'Not a finite number'

type Operator = (...args: unknown[]) => unknown
const ops = parser as unknown as { binaryOps: Record<string, Operator>; unaryOps: Record<string, Operator> }
const plainMod = ops.binaryOps['%']
const plainNeg = ops.unaryOps['-']
/**
 * An operand as the number it is written as: decimal.js reads a number
 * through its shortest string (`String(0.1)` is `0.1`), so `0.1 + 0.2` is
 * 0.3, not 0.30000000000000004, and `0.1 + 0.2 - 0.3` is 0, not 5.55e-17
 * (QA 2026-10-01). Booleans from comparisons are 1 and 0, as before.
 */
const exact = (value: unknown) => {
  // Quoted text in arithmetic (`"9007199254740993" + 0`) would be read
  // through a double and lose digits: it is not a number (QA round 3)
  if (typeof value === 'string') throw new Error(UNREADABLE_LINE_ERROR)
  return new Decimal(Number(value))
}

// Plain numbers add, subtract, multiply and divide in decimal on each
// operand's shortest form, then return to a double (ADR-20260930-014
// addendum). The percent rules below and the measurement rules
// (quantity.ts) are installed on top and fall through to these for two
// plain numbers.
const decimalOp = {
  '+': (a: unknown, b: unknown) => exact(a).plus(exact(b)).toNumber(),
  '-': (a: unknown, b: unknown) => exact(a).minus(exact(b)).toNumber(),
  '*': (a: unknown, b: unknown) => exact(a).mul(exact(b)).toNumber(),
  '/': (a: unknown, b: unknown) => exact(a).div(exact(b)).toNumber(),
}

// Percents (ADR-20260930-008). Measurements are installed on top of these
// below, so every rule here applies to plain numbers only.
ops.binaryOps['+'] = (a, b) => {
  if (a instanceof Percent && b instanceof Percent) return new Percent(exact(a).plus(exact(b)).toNumber())
  if (b instanceof Percent) return exact(a).mul(exact(b).plus(1)).toNumber()
  if (a instanceof Percent) return exact(b).mul(exact(a).plus(1)).toNumber()
  return decimalOp['+'](a, b)
}
ops.binaryOps['-'] = (a, b) => {
  if (a instanceof Percent && b instanceof Percent) return new Percent(exact(a).minus(exact(b)).toNumber())
  if (b instanceof Percent) return exact(a).mul(new Decimal(1).minus(exact(b))).toNumber()
  if (a instanceof Percent) throw new Error(PERCENT_ARITHMETIC_ERROR)
  return decimalOp['-'](a, b)
}
ops.binaryOps['*'] = (a, b) =>
  a instanceof Percent && b instanceof Percent
    ? new Percent(exact(a).mul(exact(b)).toNumber())
    : decimalOp['*'](a, b)
ops.binaryOps['/'] = (a, b) => {
  if (Number(b) === 0) throw new Error(DIVIDE_BY_ZERO_ERROR)
  return decimalOp['/'](a, b)
}
ops.binaryOps['%'] = (a, b) => {
  if (Number(b) === 0) throw new Error(DIVIDE_BY_ZERO_ERROR)
  return plainMod(Number(a), Number(b))
}
ops.binaryOps['=='] = (a, b) => Number(a) === Number(b)
ops.binaryOps['!='] = (a, b) => Number(a) !== Number(b)
ops.unaryOps['-'] = (a) => (a instanceof Percent ? new Percent(-a.fraction) : plainNeg(a))
ops.unaryOps['+'] = (a) => (a instanceof Percent ? a : Number(a))

// `log` is base 10, as a calculator key reads it; `ln` is the natural log
// (ADR-20260930-012). expr-eval's own `log` is natural.
ops.unaryOps.log = (a) => Math.log10(Number(a))
ops.unaryOps.ln = (a) => Math.log(Number(a))

// `round` and `roundTo` round half away from zero, on the number as written
// (QA round 3): `Math.round(-2.5)` is -2 while `round(2.5)` is 3, and
// `roundTo(1.005, 2)` must be 1.01. A non-integer place count is NaN, as in
// expr-eval, so the line is refused as not a finite number. The measurement
// versions (quantity.ts) call these for the amount.
const halfAwayFromZero = (value: unknown, places: number): number => {
  const scale = new Decimal(10).pow(Math.abs(places))
  const written = exact(value)
  if (places >= 0) return written.toDecimalPlaces(places, Decimal.ROUND_HALF_UP).toNumber()
  return written.div(scale).toDecimalPlaces(0, Decimal.ROUND_HALF_UP).mul(scale).toNumber()
}
ops.unaryOps.round = (a) => halfAwayFromZero(a, 0)
parser.functions.roundTo = (value: unknown, places: unknown = 0) => {
  const count = Number(places)
  return Number.isInteger(count) ? halfAwayFromZero(value, count) : NaN
}

parser.functions._percent =(typed: number) => new Percent(new Decimal(typed).div(100).toNumber())
// Targets of applyPercentWords: `20% off 50` is percentOff(20%) × 50 = 40
parser.functions.percentOff = (percent: unknown) => new Decimal(1).minus(exact(percent)).toNumber()
parser.functions.percentOn = (percent: unknown) => new Decimal(1).plus(exact(percent)).toNumber()

// Measurements (ADR-20260930-018): after the percent rules, so a Quantity is
// handled first and everything else falls through to them unchanged. Every
// other operator and function then refuses a Quantity.
installQuantityOps(parser)

// `diffDays(a, b)`, and `days until <date>` / `days since <date>` (datePrepass
// writes them as `daysBetween`): a count of days as a day Quantity, so it
// carries through names and `lineN` and adds to other times
// (`days until 12/25/2026 + 1 week`). The row shows `86 days`, which is what
// it is (ADR-20260930-018 addenda, QA rounds 3 and 4).
const plainDiffDays = parser.functions.diffDays as (startMillis: unknown, endMillis: unknown) => number
const daysBetween = (startMillis: unknown, endMillis: unknown) =>
  new Quantity(plainDiffDays(startMillis, endMillis), unitByKey('day') as Unit, true)
parser.functions.daysBetween = daysBetween
parser.functions.diffDays = daysBetween

/** Functions in `parser.functions` that take one argument */
const ONE_ARGUMENT_FUNCTIONS: ReadonlySet<string> = new Set(['fac', 'gamma', '_percent', 'percentOff', 'percentOn'])

/**
 * How many arguments `name` takes when called, as JotCalc's parser knows it:
 * every word unary operator (`sqrt`, `abs`, `round`, `log` …) takes one, and
 * so do a few functions; the rest take several. Null when `name` is not a
 * function, so `of (…)`, `x(…)` and plain brackets are not calls. The editor
 * reads it too (lib/normalizeInput.ts).
 */
export function functionArity(name: string): 'one' | 'many' | null {
  if (Object.prototype.hasOwnProperty.call(parser.functions, name)) {
    return ONE_ARGUMENT_FUNCTIONS.has(name) ? 'one' : 'many'
  }
  if (/^[A-Za-z]\w*$/.test(name) && Object.prototype.hasOwnProperty.call(ops.unaryOps, name)) return 'one'
  return null
}

const isFunctionName = (name: string) => functionArity(name) !== null

function makeSectionName(rawLine: string, index: number): string {
  return rawLine.replace(/^#+\s*/, '').trim() || `Section ${index}`
}

/**
 * Abbreviate an error message for the 28px value cell. The full message
 * stays in `error` for the tooltip.
 */
export function abbreviateError(message: string): string {
  // expr-eval: "undefined variable: X" / plan shapes: "undefined variable X",
  // "Unknown symbol: X" → "undef X"
  const undef =
    message.match(/undefined variable:?\s*([A-Za-z_$][\w$]*)/i) ??
    message.match(/unknown symbol:?\s*(\S+)/i)
  if (undef) return `undef ${undef[1]}`

  // "Unknown unit <tok> or <tok>" → "unit <tok>"
  const unit = message.match(/unknown unit\s+(\S+)/i)
  if (unit) return `unit ${unit[1].replace(/[^A-Za-z0-9.%/-]/g, '')}`

  // Everything else: first three whitespace tokens, ellipsis when truncated,
  // hard cap ~24 characters so a value cell never wraps.
  const tokens = message.trim().split(/\s+/)
  let short = tokens.slice(0, 3).join(' ')
  if (tokens.length > 3) short = `${short} …`
  if (short.length > 24) short = `${short.slice(0, 22)}…`
  return short
}

/**
 * A name the line refers to: an identifier not followed by `(`. `max(1, 2)`
 * calls the function even when the sheet has a `max = $5` line, so it neither
 * reads that line nor takes its currency (ADR-20260930-016).
 */
const REFERENCE_RE = /(?<![\w.])[A-Za-z_]\w*(?!\w|\s*\()/g

/**
 * Names that mean something to JavaScript itself: every Object.prototype
 * member (`constructor`, `toString`, `hasOwnProperty`, ...), `prototype`, and
 * any `__dunder__`. A sheet cannot assign or read them, so no line can reach
 * the prototype chain even if the formula parser's own guard were bypassed.
 */
const RESERVED_NAMES: ReadonlySet<string> = new Set([...Object.getOwnPropertyNames(Object.prototype), 'prototype'])
export function isReservedName(name: string): boolean {
  return RESERVED_NAMES.has(name) || name.startsWith('__')
}
export function reservedNameError(name: string): string {
  return `"${name}" is a reserved name and can't be used in a formula`
}

/**
 * A line's assignment: `name = expr`. The `=` is the first one that is not
 * part of `==`, `!=`, `<=` or `>=`, so `a == 1` is a comparison, not an
 * assignment to `a`. Null when the line assigns nothing. lib/summary.ts
 * reads assignments the same way.
 */
export function splitAssignment(raw: string): { name: string; expr: string } | null {
  for (let i = 0; i < raw.length; i += 1) {
    if (raw[i] !== '=') continue
    if (raw[i + 1] === '=' || /[=!<>]/.test(raw[i - 1] ?? '')) {
      if (raw[i + 1] === '=') i += 1
      continue
    }
    const name = raw.slice(0, i).trim()
    return name === '' ? null : { name, expr: raw.slice(i + 1) }
  }
  return null
}

/** The engine's message for a line that uses a name whose assignment has an error */
export function lineErrorMessage(lineNumber: number, name: string): string {
  return `Line ${lineNumber} has an error, so ${name} has no value`
}

/** What a resolved line gives the names that refer to it */
type Outcome = { value: number; quantity?: Quantity; isDate: boolean; isPercent: boolean }

/** What a line shows, from its result (design §5.6) */
type Presented = Pick<LineResult, 'display' | 'unit' | 'unitKey' | 'magnitude'> & { value: number }

/**
 * How a measurement, an amount of money or a rate is shown. `converted` is
 * true when the line ends in `to <unit>`, so a time shows that one unit.
 */
function presentQuantity(q: Quantity, converted: boolean, locale: string): Presented {
  const presented = presentQuantityValue(q, converted, locale)
  // An intensive quantity (a temperature, speed, data rate, fuel figure,
  // pressure, frequency, or any per-unit compound) is not an amount: like a
  // percent or a rate it has no magnitude, so no total, count, subtotal or
  // share adds it (QA 2026-10-01: 70 °F + 72 °F rows totalled 142 °F)
  if (isIntensive(q.unit)) delete presented.magnitude
  return presented
}

const INTENSIVE_KINDS: ReadonlySet<string> = new Set([
  'temperature', 'speed', 'dataRate', 'fuelEconomy', 'fuelConsumption', 'pressure', 'frequency',
])

/** True for a quantity that does not add up across lines */
export function isIntensive(unit: Unit): boolean {
  if (INTENSIVE_KINDS.has(unit.kind)) return true
  return Object.values(unit.parts ?? {}).some((exp) => exp < 0)
}

function presentQuantityValue(q: Quantity, converted: boolean, locale: string): Presented {
  const { unit } = q
  // `-0 kg` shows `0 kg`
  const amount = q.amount === 0 ? 0 : q.amount
  if (!Number.isFinite(amount)) throw new Error(NOT_A_NUMBER_ERROR)
  if (unit.kind === 'temperature') checkAbsoluteZero(amount, unit)
  if (unit.kind === 'money') {
    // The currency contract (ADR-001): `value` is USD; the rest is in the currency
    const code = unit.currency as string
    const fiat = isFiat(code)
    return {
      value: usdValue(q),
      display: fiat ? formatCurrency(amount, locale) : formatNumber(amount, locale),
      unit: code,
      unitKey: code,
      // Fiat rows show cents, so totals add the cents shown (ADR-20260930-017)
      magnitude: fiat ? roundFiat(amount) : amount,
    }
  }
  if (unit.per) {
    // A rate or price is not an amount: no magnitude, so it is never totalled
    return {
      value: usdValue(q),
      display: isFiat(unit.per.currency) ? formatCurrency(amount, locale) : formatNumber(amount, locale),
      unit: unit.symbol,
      unitKey: unit.key,
    }
  }
  const factor = unit.factor
  if (isClockTime(unit)) {
    // Every clock time totals under `time`, in seconds (ADR-20260930-023)
    if (q.typed) {
      return {
        value: amount,
        display: formatNumber(amount, locale),
        unit: unitLabel(unit.key, amount),
        unitKey: TIME_KEY,
        magnitude: new Decimal(amount).mul(factor).toNumber(),
      }
    }
    if (converted) {
      const shown = roundMeasurement(amount)
      return {
        value: amount,
        display: formatMeasurement(shown, locale),
        unit: unitLabel(unit.key, shown),
        unitKey: TIME_KEY,
        // The exact duration, not the rounded figure: a time TOTAL is shown
        // as a composite clock time, so adding `1.67 h` would print 1 h 40
        // min 12 s for `100 min to h` (ADR-20260930-023 addendum, QA round
        // 3). Float residue below a nanosecond is dropped.
        magnitude: new Decimal(amount).mul(factor).toDecimalPlaces(9).toNumber(),
      }
    }
    const seconds = new Decimal(amount).mul(factor).toNumber()
    return { value: seconds, display: formatTime(seconds, locale), unitKey: TIME_KEY, magnitude: timeTotalSeconds(seconds) }
  }
  if (q.typed) {
    return { value: amount, display: formatNumber(amount, locale), unit: unitLabel(unit.key, amount), unitKey: unit.key, magnitude: amount }
  }
  // A computed measurement shows ADR-009 precision, and totals add what it shows
  const shown = roundMeasurement(amount)
  return {
    value: amount,
    display: formatMeasurement(shown, locale),
    unit: unitLabel(unit.key, shown),
    unitKey: unit.key,
    magnitude: shown,
  }
}

/**
 * A line that is only a currency or coin (`BTC`, `btc`, `bitcoin`, `€`) asks
 * what one of it is worth: it reads as `1 BTC in USD`. USD alone is `1 USD`. A name
 * the sheet assigns is left as it is.
 */
function bareCurrencyValue(expression: string, assigned: ReadonlySet<string>): string {
  if (assigned.has(expression)) return expression
  const code = /^(?:[A-Za-z]+|[$€£¥])$/.test(expression) ? currencyCode(expression) : null
  if (code === null) return expression
  return code === 'USD' ? '1 USD' : `1 ${code} in USD`
}

export function evaluateDocument(lines: string[], locale = 'en-US'): EngineResponse {
  // Resolved `lineN` values (numbers and dates); quantities are in `quantityOf`
  const context: Record<string, number> = Object.create(null) as Record<string, number>
  const results: LineResult[] = Array.from({ length: lines.length })
  const pending = new Set<number>()
  const sections: Record<string, number> = {}
  let currentSection: string | null = null
  let lastLineVariable = ''

  lines.forEach((rawLine, idx) => {
    const lineNumber = idx + 1
    const type = detectType(rawLine)

    if (type === 'heading') {
      currentSection = makeSectionName(rawLine, lineNumber)
      sections[currentSection] = 0
      results[idx] = { line: lineNumber, raw: rawLine, type, section: currentSection }
      return
    }

    results[idx] = {
      line: lineNumber,
      raw: rawLine,
      type,
      section: currentSection ?? undefined,
    }

    if (type === 'calc') {
      pending.add(idx)
    }
  })

  // Attempt to resolve calculations, allowing forward/back references with retries.
  const maxIterations = Math.max(1, lines.length * 2)
  // Last error message per unresolved line, flushed once the retry loop gives
  // up (a pass with no progress means all context is final — nothing left that
  // could satisfy the remaining lines).
  const pendingErrors = new Map<number, string>()
  // `context`, `quantityOf`, `dateNames` and `percentNames` hold the resolved
  // `lineN` names, which each name exactly one line. Assigned variables are
  // resolved per line instead (see `namesFor`).
  //
  // The measurement, amount of money or rate a resolved `lineN` holds
  const quantityOf = new Map<string, Quantity>()
  // `lineN` that hold a date (epoch millis): spans after them are date
  // arithmetic (`start + 6 weeks`), and using them as a plain number
  // (`start + 6`) is an error rather than a millisecond count.
  const dateNames = new Set<string>()
  // `lineN` that hold a percent (`vat = 20%`): `100 + line1` adds 20%
  const percentNames = new Set<string>()

  // Each line's assignment (`name = …`, never `==`, `<=`, `>=`, `!=`), and
  // each variable's assignment lines in sheet order
  const assignmentOf = lines.map((raw) => (detectType(raw) === 'calc' ? splitAssignment(raw) : null))
  const assignmentsOf = new Map<string, number[]>()
  assignmentOf.forEach((assignment, idx) => {
    if (assignment === null) return
    const at = assignmentsOf.get(assignment.name)
    if (at) at.push(idx)
    else assignmentsOf.set(assignment.name, [idx])
  })
  // Names the sheet assigns: in a bare position they win over a currency or
  // unit word of the same spelling (`sol = 5`, `m = 5` then `m * 2`)
  const assignedNames: ReadonlySet<string> = new Set(assignmentsOf.keys())
  // What each resolved assignment line gave its variable
  const outcomes = new Map<number, Outcome>()

  /**
   * The assignment a name on line `idx` means (ADR-20260930-013): its latest
   * assignment above the line or, when there is none above, its first one
   * below. `x = 5` / `y = x + z` / `x = 100` / `z = 1` gives y = 6.
   */
  const assignmentFor = (name: string, idx: number): number | undefined => {
    const at = assignmentsOf.get(name)
    if (!at) return undefined
    let above: number | undefined
    for (const line of at) {
      if (line < idx) above = line
      else if (line > idx) return above ?? line
    }
    return above
  }

  /**
   * The names line `idx` uses, and only those: each variable as the
   * assignment chosen for this line left it, each `lineN` as its line did.
   * A variable whose assignment has not resolved (yet) is set to undefined,
   * so the line waits for it, or fails, rather than reading another
   * assignment's value. A measurement or amount of money is its Quantity.
   */
  const namesFor = (idx: number, expression: string) => {
    const values: Record<string, unknown> = Object.create(null) as Record<string, unknown>
    const dates = new Set<string>()
    const percents = new Set<string>()
    for (const [name] of expression.matchAll(REFERENCE_RE)) {
      if (name in values) continue
      if (assignedNames.has(name)) {
        const at = assignmentFor(name, idx)
        const outcome = at === undefined ? undefined : outcomes.get(at)
        values[name] = outcome?.quantity ?? outcome?.value
        if (!outcome) continue
        if (outcome.isDate) dates.add(name)
        if (outcome.isPercent) percents.add(name)
      } else if (name in context) {
        const quantity = quantityOf.get(name)
        if (quantity) values[name] = quantity
        if (dateNames.has(name)) dates.add(name)
        if (percentNames.has(name)) percents.add(name)
      }
    }
    return { values, dates, percents }
  }

  // The same text parses the same way on every pass
  const parsed = new Map<string, ReturnType<typeof parser.parse>>()
  const parse = (text: string) => {
    let expr = parsed.get(text)
    if (expr === undefined) {
      expr = guardConditions(parser.parse(text) as unknown as { tokens: Array<{ type: string; value: unknown }> }) as unknown as ReturnType<typeof parser.parse>
      parsed.set(text, expr)
    }
    return expr
  }

  for (let i = 0; i < maxIterations && pending.size > 0; i += 1) {
    let progressed = false
    // Alternate the direction of each pass: a chain of forward references
    // (`a = b + 1` / `b = c + 1` / …) resolves in one backward pass instead
    // of one line per pass
    const order = Array.from(pending)
    if (i % 2 === 1) order.reverse()
    for (const idx of order) {
      const rawLine = lines[idx]
      const assignment = assignmentOf[idx]
      const variableName = assignment?.name
      const expression = assignment ? assignment.expr.trim() : bareCurrencyValue(rawLine.trim(), assignedNames)
      const names = namesFor(idx, expression)

      try {
        for (const name of [variableName ?? '', ...Array.from(expression.matchAll(/[A-Za-z_]\w*/g), (m) => m[0])]) {
          if (name !== '' && isReservedName(name)) throw new Error(reservedNameError(name))
        }
        // `X to U` / `X in U` / `X as U`: the whole of X converts (ADR-20260930-020)
        const split = splitTarget(asciiOperators(expression))
        const pre = prepassDates(split.expr, names.dates)
        const dateAsNumber = usesDateAsNumber(pre.expr, names.dates)

        // No `line` member scope: `line.line1` would be a reference the summary
        // cannot see, and it hid a variable named `line` (ADR-20260930-026).
        const scope: Record<string, unknown> = Object.assign(Object.create(context) as Record<string, unknown>, names.values)
        // A percent variable or `lineN` is a percent in the expression too
        for (const name of names.percents) {
          const fraction = name in names.values ? names.values[name] : context[name]
          if (typeof fraction === 'number') scope[name] = new Percent(fraction)
        }
        /** Lex and evaluate the expression in the line's unit set (§5.4.2) */
        const run = (text: string): unknown => {
          const lexed = quantify(normalizeExpression(text, names.percents), {
            assigned: assignedNames,
            isFunction: isFunctionName,
          })
          const unitKeys = new Set(lexed.unitKeys)
          if (split.targetKey !== null) unitKeys.add(split.targetKey)
          for (const name of lexed.names) {
            const value = scope[name]
            if (value instanceof Quantity) unitKeys.add(value.unit.key)
          }
          // A variable named like a function (`min = 3`) is read through its alias
          for (const [name, alias] of lexed.renamed) scope[alias] = scope[name]
          const expr = parse(lexed.expr)
          return runInLine(unitKeys, () => expr.evaluate(scope as Parameters<typeof parser.evaluate>[1]))
        }

        if (dateAsNumber) {
          // A line that is not a calculation at all (`note (QA 2026-09-30)`)
          // says it can't be read, rather than blaming the date in it. A name
          // the sheet assigns keeps its own error (it may still resolve).
          let failure: Error | null = null
          try {
            run(pre.expr)
          } catch (error) {
            failure = error instanceof Error ? error : new Error(String(error))
          }
          // A date plus a time (`today + 2h`, `start + d`) is date arithmetic:
          // the date, read as a number, is what the time refused
          if (failure === null || failure.message.startsWith(TIME_NEEDS_UNIT_ERROR)) throw new Error(DATE_ARITHMETIC_ERROR)
          const missing = failure.message.match(/^undefined variable: (\w+)$/)?.[1]
          throw missing !== undefined && assignedNames.has(missing) ? failure : new Error(UNREADABLE_LINE_ERROR)
        }

        // `500 GB at 100 Mbps` is a transfer time, read before the units pass
        const transfer = parseDataTransfer(pre.expr)
        let evaluated: unknown = transfer ?? run(pre.expr)
        if (split.target !== null) {
          // `days until 12/25/2026 to h`: a day count converts as days
          const days = pre.kind === 'duration' && typeof evaluated === 'number'
          evaluated = convertTo(days ? new Quantity(evaluated as number, unitByKey('day') as Unit) : evaluated, split.target)
        }
        const isPercent = evaluated instanceof Percent

        const kind: LineKind =
          transfer !== null ? 'duration' : pre.kind === 'number' && isPercent ? 'percent' : pre.kind
        let quantity: Quantity | undefined
        let presented: Presented
        if (evaluated instanceof Quantity) {
          quantity = evaluated
          presented = presentQuantity(evaluated, split.target !== null, locale)
        } else {
          const result = evaluated instanceof Percent ? evaluated.fraction : (evaluated as number)
          // ∞ and NaN are never shown as answers (ADR-20260930-015)
          if (typeof result === 'number' && !Number.isFinite(result)) {
            throw new Error(kind === 'date' ? INVALID_DATE_ERROR : NOT_A_NUMBER_ERROR)
          }
          // A quoted string is text, not an answer: `"abc"` showed NaN and
          // `"12345678901234567"` showed digits JotCalc never computed (QA round 3)
          if (typeof result === 'string') throw new Error(UNREADABLE_LINE_ERROR)
          presented = presentPlain(result, kind, locale)
        }
        const { value } = presented

        const outcome: Outcome = { value, quantity, isDate: kind === 'date', isPercent: kind === 'percent' }
        if (variableName !== undefined) outcomes.set(idx, outcome)
        const lineName = `line${idx + 1}`
        context[lineName] = value
        if (quantity) quantityOf.set(lineName, quantity)
        if (outcome.isDate) dateNames.add(lineName)
        if (outcome.isPercent) percentNames.add(lineName)
        lastLineVariable = `line${idx + 1}`

        results[idx] = {
          ...results[idx],
          value,
          display: presented.display,
          kind,
          unit: presented.unit,
          ...(presented.unitKey !== undefined ? { unitKey: presented.unitKey } : {}),
          ...(presented.magnitude !== undefined ? { magnitude: presented.magnitude } : {}),
        }
        pending.delete(idx)
        pendingErrors.delete(idx)
        progressed = true
      } catch (error) {
        // Delay error reporting until attempts exhausted.
        const message = error instanceof Error ? error.message : 'Unable to evaluate line'
        pendingErrors.set(idx, message)
      }
    }
    if (!progressed) break
  }

  // Surface errors for lines that never resolved. (The previous
  // `i === maxIterations - 1` condition was unreachable — the loop always
  // broke on a no-progress pass first — so `error` was never recorded.)
  // A name whose assignment failed is not "undefined": say which line failed
  // (`x = 10 / 0` / `x + 1` → "Line 1 has an error, so x has no value")
  for (const [idx, original] of pendingErrors) {
    const missing = original.match(/^undefined variable: ([A-Za-z_]\w*)$/)?.[1]
    const at = missing !== undefined && assignedNames.has(missing) ? assignmentFor(missing, idx) : undefined
    const message = at !== undefined && pendingErrors.has(at) ? `${lineErrorMessage(at + 1, missing ?? '')}` : original
    results[idx] = { ...results[idx], error: message, errorShort: abbreviateError(message) }
  }

  // Compute totals after resolving. Date values are epoch milliseconds, so
  // one date line would ruin the total — only numbers and durations total
  // (a percent is a rate, not an amount).
  // Added in decimal, so 0.1 + 0.2 - 0.3 across lines is 0 (QA 2026-10-01)
  let runningTotal = new Decimal(0)
  const sectionSums = new Map<string, Decimal>()
  let activeSection: string | null = null
  results.forEach((lineResult) => {
    if (lineResult.type === 'heading') {
      activeSection = lineResult.section ?? null
      return
    }
    if (typeof lineResult.value === 'number' && lineResult.kind !== 'date' && lineResult.kind !== 'percent') {
      runningTotal = runningTotal.plus(exact(lineResult.value))
      if (activeSection) {
        sectionSums.set(activeSection, (sectionSums.get(activeSection) ?? new Decimal(0)).plus(exact(lineResult.value)))
      }
    }
  })
  for (const [section, sum] of sectionSums) sections[section] = sum.toNumber()

  // Attach each section's subtotal to its heading LineResult so the value
  // column can render it (UI shows `—` for `#` titles, subtotal for `##`+).
  results.forEach((lineResult) => {
    if (lineResult.type === 'heading' && lineResult.section !== undefined) {
      lineResult.subtotal = sections[lineResult.section] ?? 0
    }
  })

  return {
    lines: results,
    runningTotal: runningTotal.toNumber(),
    sections,
    timestamp: Date.now(),
    lastLineVariable,
  }
}

/** A plain number, percent, date or `diffDays` duration (unchanged by unit math) */
function presentPlain(value: number, kind: LineKind, locale: string): Presented {
  if (kind === 'date') {
    return { value, display: Number.isFinite(value) ? DateTime.fromMillis(value).toFormat('MMM d yyyy') : undefined }
  }
  if (kind === 'percent') {
    // 0.2 shows as 20 %; a percent is a rate, not an amount to total
    return { value, display: formatNumber(new Decimal(value).mul(100).toNumber(), locale), unit: '%' }
  }
  if (kind === 'duration') {
    // diffDays duration: whole days with a muted `days` unit; it totals with
    // other clock times under `time`, in seconds (ADR-20260930-023)
    const days = Math.round(value)
    return { value, display: formatNumber(days, locale), unit: 'days', unitKey: TIME_KEY, magnitude: days * 86_400 }
  }
  return { value, display: formatNumber(value, locale), magnitude: typeof value === 'number' ? value : undefined }
}
