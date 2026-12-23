import { DateTime } from 'luxon'
import type { LineKind } from './types'

export type DatePrepassResult = {
  /** Expression after natural-date rewrites (unchanged when nothing matched) */
  expr: string
  /** Kind inferred from the outermost call of the rewritten expression */
  kind: LineKind
}

/** Functions whose outermost occurrence makes a line a date or a duration */
const KIND_BY_FUNCTION: Record<string, LineKind> = {
  date: 'date',
  today: 'date',
  now: 'date',
  addDays: 'date',
  addMonths: 'date',
  addYears: 'date',
  addHours: 'date',
  tz: 'date',
  diffDays: 'duration',
  daysBetween: 'duration',
}

/** Calls whose result is a date (epoch millis) */
const DATE_RETURNING: ReadonlySet<string> = new Set(['date', 'today', 'now', 'addDays', 'addMonths', 'addYears', 'addHours', 'tz'])
/** Calls that take a date as an argument */
const DATE_ARGUMENT: ReadonlySet<string> = new Set(['addDays', 'addMonths', 'addYears', 'addHours', 'tz', 'diffDays', 'daysBetween'])

/**
 * The engine's message for arithmetic that would treat a date as a plain
 * number (`start + 6`, `date × 2`). lib/errorWording.ts words it for people.
 */
export const DATE_ARITHMETIC_ERROR = 'Date arithmetic: add days, weeks, months or years to a date'

/**
 * How a span moves a date. Months and years are calendar steps, not a fixed
 * number of days (ADR-20260930-007): Jan 31 + 1 month is Feb 28, and
 * Jan 1 2028 + 1 year is Jan 1 2029 across the leap day.
 */
const SPAN_STEP: Record<string, { fn: string; per: number }> = {
  d: { fn: 'addDays', per: 1 },
  w: { fn: 'addDays', per: 7 },
  m: { fn: 'addMonths', per: 1 },
  y: { fn: 'addYears', per: 1 },
}

const MONTH_NUMBER: Record<string, number> = {
  jan: 1,
  feb: 2,
  mar: 3,
  apr: 4,
  may: 5,
  jun: 6,
  jul: 7,
  aug: 8,
  sep: 9,
  oct: 10,
  nov: 11,
  dec: 12,
}
const MONTH =
  '(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\\.?'
const ORDINAL = '(?:st|nd|rd|th)?'
/** `Oct 12 2026`, `October 12, 2026`, `Oct 12th, 2026` */
const MONTH_DAY_YEAR = String.raw`\b${MONTH}\s+\d{1,2}${ORDINAL},?\s+\d{4}\b`
/** `12 Oct 2026`, `12th October, 2026` */
const DAY_MONTH_YEAR = String.raw`\b\d{1,2}${ORDINAL}\s+${MONTH},?\s+\d{4}\b`

/** Every date literal the pre-pass understands, as one alternation */
const DATE_LITERAL = [
  MONTH_DAY_YEAR,
  DAY_MONTH_YEAR,
  String.raw`\b\d{1,2}\/\d{1,2}\/\d{4}\b`,
  // ISO-shaped, padded or not: a date, and one that names no day
  // (`2026-13-5`, `1500-20-10`) is refused by toISODate, never subtracted
  // (ADR-20260930-015 addendum). `2026 - 12 - 25` with spaces is arithmetic.
  String.raw`\b\d{4}-\d{1,2}-\d{1,2}\b`,
].join('|')

/** `YYYY-MM-DD` for a real calendar date, else null */
function isoFromParts(year: number, month: number, day: number): string | null {
  const parsed = DateTime.fromObject({ year, month, day })
  return parsed.isValid ? parsed.toISODate() : null
}

/** A numeric date literal that names no day (`2/30/2026`, `2026-02-30`) */
export const INVALID_DATE_ERROR = 'Invalid date'
/** `25/12/2026`: a real day only when read day-first, which JotCalc does not do */
export const DAY_FIRST_DATE_ERROR = 'Dates are month/day/year'
/** `12/25/202`, `12/25/26`: a month and day, then a year cut short */
export const SHORT_YEAR_DATE_ERROR = 'Date with a short year'

/**
 * An unspaced `M/D/YY` or `M/D/YYY` run: a month 1-12, a day 1-31, and two or
 * three digits; or an ISO-shaped `YYY-M-D` run, a three-digit year (unit
 * math, 2026-10-01: `202-12-25` would be 165 days or a subtraction). Typed division is spaced by the editor (`a ÷ b ÷ c`), so this
 * shape only arrives as a date: one whose year is being edited (ADR-027 holds
 * it unspaced), a paste, or older sheet text. A whole run only: not part of a
 * longer slash chain, a decimal or a word (`1/12/25/202`, `12/25/202.5`).
 */
export const SHORT_YEAR_DATE_RE =
  /(?<![\w./])(\d{1,2})\/(\d{1,2})\/(\d{2,3})(?![\w./])|(?<![\w.-])(\d{3})-(\d{1,2})-(\d{1,2})(?![\w.-])/g

/**
 * Throw SHORT_YEAR_DATE_ERROR when `expr` holds a short-year date outside a
 * string (ADR-20260930-028), rather than let it divide: `12/25/202` would be
 * 0.002376, a confident wrong number for a date. `13/5/25` (no month 13) and
 * `10/2/2` (one digit) stay division.
 */
function refuseShortYearDates(expr: string): void {
  replaceOutsideStrings(expr, SHORT_YEAR_DATE_RE, (match, ...groups: string[]) => {
    const [slashMonth, slashDay, , , isoMonth, isoDay] = groups
    const [m, d] = [Number(slashMonth ?? isoMonth), Number(slashDay ?? isoDay)]
    if (m >= 1 && m <= 12 && d >= 1 && d <= 31) throw new Error(`${SHORT_YEAR_DATE_ERROR}: ${match}`)
    return match
  })
}

/**
 * Convert a matched date literal (US M/D/YYYY, ISO YYYY-MM-DD, or a month
 * name: `Oct 12 2026`, `October 12, 2026`, `12 Oct 2026`) to ISO.
 *
 * A numeric literal that is not a calendar date is refused rather than left
 * as division or subtraction (ADR-20260930-015): `25/12/2026` throws
 * DAY_FIRST_DATE_ERROR (it is only a day read day-first), `2/30/2026` and
 * `2026-02-30` throw INVALID_DATE_ERROR. A month-name literal that is not a
 * day (`Feb 30 2026`) returns null and is left alone, as before.
 */
function toISODate(literal: string): string | null {
  const us = literal.match(/^(\d{1,2})\/(\d{1,2})\/(\d{4})$/)
  if (us) {
    const [first, second, year] = [Number(us[1]), Number(us[2]), Number(us[3])]
    const iso = isoFromParts(year, first, second)
    if (iso) return iso
    if (isoFromParts(year, second, first)) throw new Error(`${DAY_FIRST_DATE_ERROR}: ${literal}`)
    throw new Error(`${INVALID_DATE_ERROR}: ${literal}`)
  }
  if (/^\d{4}-\d{1,2}-\d{1,2}$/.test(literal)) {
    const [year, month, day] = literal.split('-').map(Number)
    // `2026-1-5` is Jan 5 2026, written unpadded
    const iso = isoFromParts(year, month, day)
    if (!iso) throw new Error(`${INVALID_DATE_ERROR}: ${literal}`)
    return iso
  }
  const words = literal.replace(/[.,]/g, ' ').trim().split(/\s+/)
  if (words.length !== 3) return null
  const [first, second, year] = words
  const monthFirst = /^[A-Za-z]/.test(first)
  const monthWord = (monthFirst ? first : second).slice(0, 3).toLowerCase()
  const dayWord = (monthFirst ? second : first).replace(/\D+$/, '')
  const month = MONTH_NUMBER[monthWord]
  if (month === undefined) return null
  return isoFromParts(Number(year), month, Number(dayWord))
}

/**
 * Apply regex → fn only outside double-quoted string literals, so rewrites
 * cannot corrupt arguments like date("today") or date("12/1/2026").
 */
function replaceOutsideStrings(
  expr: string,
  regex: RegExp,
  fn: (match: string, ...groups: string[]) => string,
): string {
  return expr
    .split(/("[^"]*")/)
    .map((part) => (part.startsWith('"') ? part : part.replace(regex, fn)))
    .join('')
}

/** Index of the `)` closing the `(` at `open`, skipping strings; -1 when unbalanced. */
function closingParen(text: string, open: number): number {
  let depth = 0
  for (let i = open; i < text.length; i += 1) {
    const ch = text[i]
    if (ch === '"') {
      const close = text.indexOf('"', i + 1)
      if (close === -1) return -1
      i = close
    } else if (ch === '(') depth += 1
    else if (ch === ')') {
      depth -= 1
      if (depth === 0) return i
    }
  }
  return -1
}

/** Index of the `(` opening the `)` at `close`, skipping strings; -1 when unbalanced. */
function openingParen(text: string, close: number): number {
  let depth = 0
  for (let i = close; i >= 0; i -= 1) {
    const ch = text[i]
    if (ch === '"') {
      const open = text.lastIndexOf('"', i - 1)
      if (open === -1) return -1
      i = open
    } else if (ch === ')') depth += 1
    else if (ch === '(') {
      depth -= 1
      if (depth === 0) return i
    }
  }
  return -1
}

/** True when offset `at` sits inside a double-quoted string. */
function insideString(text: string, at: number): boolean {
  return (text.slice(0, at).match(/"/g)?.length ?? 0) % 2 === 1
}

/**
 * Start offset of the date operand that ends right before `end` (spaces
 * allowed): a date variable or `lineN`, or a call that returns a date
 * (`today()`, `date("…")`, `addDays(…)`). Null when there is none.
 */
function dateOperandStart(text: string, end: number, dateNames: ReadonlySet<string>): number | null {
  let j = end - 1
  while (j >= 0 && /\s/.test(text[j])) j -= 1
  if (j < 0) return null
  if (text[j] === ')') {
    const open = openingParen(text, j)
    if (open <= 0) return null
    const name = text.slice(0, open).match(/([A-Za-z_$][\w$]*)\s*$/)
    if (!name || !DATE_RETURNING.has(name[1])) return null
    return open - name[0].length
  }
  const name = text.slice(0, j + 1).match(/(?<![\w$.])([A-Za-z_$][\w$]*)$/)
  if (!name || !dateNames.has(name[1])) return null
  return j + 1 - name[1].length
}

// `+ 6w`, `- 42 days`, `+ 1 month`: the sign, a count and a span unit
const SPAN_RE = /([+\-−–—])\s*(\d+(?:\.\d+)?)\s*(days?|weeks?|months?|years?|[dwmy])(?![\w$])/gi

/**
 * `<date> ± N unit` → `addDays(<date>, ±days)` for days and weeks, or
 * `addMonths` / `addYears` for months and years, repeated so chains work
 * (`start + 6 weeks + 2 days`). The date is anything `dateOperandStart`
 * accepts. Spans that follow a plain number are left alone.
 */
function rewriteSpans(expr: string, dateNames: ReadonlySet<string>): string {
  let out = expr
  for (let guard = 0; guard < 64; guard += 1) {
    let rewritten: string | null = null
    for (const match of out.matchAll(SPAN_RE)) {
      const at = match.index ?? 0
      if (insideString(out, at)) continue
      const start = dateOperandStart(out, at, dateNames)
      if (start === null) continue
      const [whole, sign, count, unit] = match
      const step = SPAN_STEP[unit[0].toLowerCase()]
      const amount = Number(count) * step.per
      const operand = out.slice(start, at).trim()
      rewritten = `${out.slice(0, start)}${step.fn}(${operand}, ${sign === '+' ? amount : -amount})${out.slice(at + whole.length)}`
      break
    }
    if (rewritten === null) return out
    out = rewritten
  }
  return out
}

/**
 * Name of the outermost function call when the expression IS exactly one call
 * (balanced parens ending the string); null otherwise. `diffDays(a, b) * 24`
 * returns null — the outermost construct there is arithmetic, not a call.
 */
export function outermostCallName(expr: string): string | null {
  const match = expr.match(/^[A-Za-z_$][A-Za-z0-9_$]*\s*\(/)
  if (!match) return null
  const open = expr.indexOf('(')
  let depth = 0
  for (let i = open; i < expr.length; i += 1) {
    if (expr[i] === '(') depth += 1
    else if (expr[i] === ')') {
      depth -= 1
      if (depth === 0) return i === expr.length - 1 ? expr.slice(0, open).trim() : null
    }
  }
  return null
}

export function inferLineKind(expr: string): LineKind {
  const fn = outermostCallName(expr.trim())
  return (fn !== null && KIND_BY_FUNCTION[fn]) || 'number'
}

/** The expression with redundant outer brackets removed: `((start))` → `start`. */
function unwrap(expr: string): string {
  let text = expr.trim()
  while (text.startsWith('(') && closingParen(text, 0) === text.length - 1) text = text.slice(1, -1).trim()
  return text
}

/**
 * True when the expression uses a date as a plain number: a date operand (a
 * date variable or `lineN`, or a call returning a date) that is neither the
 * whole expression nor a whole argument of a call that takes dates
 * (`addDays`, `addMonths`, `addYears`, `addHours`, `tz`, `diffDays`). Run on
 * the pre-pass output, so spans (`start + 6 weeks`) have already become calls.
 *
 * `start + 6`, `start × 2`, `12/25/2026 - 12/24/2026` and `round(start)` are
 * misuse; `start`, `addDays(start, 42)` and `diffDays(a, b) × 24` are not.
 */
export function usesDateAsNumber(expr: string, dateNames: ReadonlySet<string>): boolean {
  const text = unwrap(expr)
  /** Enclosing brackets, innermost last: the call name, or '' for plain brackets */
  const stack: string[] = []
  const allowed = (start: number, end: number): boolean => {
    if (start === 0 && end === text.length) return true
    const parent = stack[stack.length - 1]
    if (parent === undefined || !DATE_ARGUMENT.has(parent)) return false
    const before = text.slice(0, start).trimEnd().slice(-1)
    const after = text.slice(end).trimStart()[0]
    return (before === '(' || before === ',') && (after === ',' || after === ')')
  }

  let i = 0
  while (i < text.length) {
    const ch = text[i]
    if (ch === '"') {
      const close = text.indexOf('"', i + 1)
      i = close === -1 ? text.length : close + 1
      continue
    }
    if (ch === '(') {
      stack.push('')
      i += 1
      continue
    }
    if (ch === ')') {
      stack.pop()
      i += 1
      continue
    }
    if (/\d/.test(ch)) {
      // A number, including exponent or unit letters glued to it (`1e5`, `6w`).
      i += text.slice(i).match(/^[\w.]+/)?.[0].length ?? 1
      continue
    }
    const word = text.slice(i).match(/^[A-Za-z_$][\w$]*/)?.[0]
    if (!word) {
      i += 1
      continue
    }
    const afterWord = i + word.length
    const open = afterWord + (text.slice(afterWord).match(/^\s*/)?.[0].length ?? 0)
    const isCall = text[open] === '('
    const preceded = text[i - 1] === '.'
    if (!preceded && isCall && DATE_RETURNING.has(word)) {
      const close = closingParen(text, open)
      if (close !== -1 && !allowed(i, close + 1)) return true
    } else if (!preceded && !isCall && dateNames.has(word) && !allowed(i, afterWord)) {
      return true
    }
    if (isCall) {
      stack.push(word)
      i = open + 1
    } else i = afterWord
  }
  return false
}

/**
 * Natural-date pre-pass: rewrite the design's date phrasings into the
 * luxon-backed function forms the parser already understands. Runs before
 * normalizeExpression, on the assignment-stripped right-hand side.
 *
 * `dateNames` are the sheet's names (variables and `lineN`) that currently
 * hold a date; spans after them are rewritten too.
 *
 * Ordered rewrites (most specific first):
 *   0. an unspaced short-year date (`12/25/202`, `12/25/26`) throws
 *      SHORT_YEAR_DATE_ERROR (see refuseShortYearDates)
 *   1. `days until <date>` → daysBetween(today(), date("<ISO>")), a day Quantity
 *      `days since <date>` → daysBetween(date("<ISO>"), today())   (end − start)
 *   2. date literals (US `M/D/YYYY`, ISO `YYYY-MM-DD`, `Oct 12 2026`,
 *      `October 12, 2026`, `12 Oct 2026`) → date("YYYY-MM-DD"); a numeric
 *      literal that is not a calendar date throws (see toISODate)
 *   3. bare `today` / `now` word → today() / now() (skipped when already a call)
 *   4. `<date> ± N unit` (unit d|w|m|y or day(s)|week(s)|month(s)|year(s))
 *      → addDays(<date>, ±N·{1,7}) or addMonths / addYears(<date>, ±N),
 *      calendar steps via luxon, where <date> is a date name,
 *      today()/now(), date("…") or another date-returning call
 */
export function prepassDates(expr: string, dateNames: ReadonlySet<string> = new Set()): DatePrepassResult {
  // 0) a short-year date is refused, never divided (ADR-20260930-028)
  refuseShortYearDates(expr)

  let out = expr

  // 1) days until / days since <date>
  out = replaceOutsideStrings(
    out,
    new RegExp(String.raw`\bdays\s+until\s+(${DATE_LITERAL})`, 'gi'),
    (match, dateText: string) => {
      const iso = toISODate(dateText)
      return iso ? `daysBetween(today(), date("${iso}"))` : match
    },
  )
  out = replaceOutsideStrings(
    out,
    new RegExp(String.raw`\bdays\s+since\s+(${DATE_LITERAL})`, 'gi'),
    (match, dateText: string) => {
      const iso = toISODate(dateText)
      return iso ? `daysBetween(date("${iso}"), today())` : match
    },
  )

  // 2) date literals → date("YYYY-MM-DD"). ISO text is a date too
  //    (`2026-12-25` is Dec 25 2026, not 1,989; ADR-20260930-015), and a
  //    numeric literal that names no day is an error, never arithmetic.
  out = replaceOutsideStrings(
    out,
    new RegExp(DATE_LITERAL, 'gi'),
    (match) => {
      const iso = toISODate(match)
      return iso ? `date("${iso}")` : match
    },
  )

  // 3) bare today/now → call form (negative lookahead keeps today() intact)
  out = replaceOutsideStrings(out, /\b(today|now)\b(?!\s*\()/gi, (word) => `${word.toLowerCase()}()`)

  // 4) spans after a date
  out = rewriteSpans(out, dateNames)

  const kind: LineKind = dateNames.has(unwrap(out)) ? 'date' : inferLineKind(out)
  return { expr: out, kind }
}
