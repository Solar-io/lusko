/**
 * Plain-language wording for engine errors (L5, L6, S3). This is a UI-side
 * mapping: the engine's `error` / `errorShort` strings are left as they are.
 */

export type ErrorDescription = {
  /** What is wrong, in one short sentence without a full stop */
  reason: string
  /** What to do about it */
  nextStep: string
  /** The offending word to underline; null means underline the whole line */
  token: string | null
}

import { DELETED_LINE_NUMBER } from './lineRefs'
import { resolveUnit } from '../modules/engine/units'

const DELETED_LINE_REF = `line${DELETED_LINE_NUMBER}`
const IDENTIFIER = '[A-Za-z_$][\\w$]*'
const UNDEFINED_RE = new RegExp(`undefined variable:?\\s*(${IDENTIFIER})`, 'i')
const UNKNOWN_UNIT_RE = /unknown unit\s+(\S+)/i
const INCOMPATIBLE_RE = /incompatible units/i
const NO_RATE_RE = /no exchange rate for (\w+)/i
const PARSE_RE = /parse error|unexpected|\bEOF\b/i
const DATE_ARITHMETIC_RE = /date arithmetic/i
const PERCENT_ARITHMETIC_RE = /percent arithmetic/i
// Engine messages from modules/engine (evaluate.ts, datePrepass.ts)
const AMBIGUOUS_COMMA_RE = /^ambiguous comma: (.+?) or (.+)$/i
const MISPLACED_COMMA_RE = /^misplaced comma: (.+?) or (.+)$/i
const NAME_LINE_ERROR_RE = /^line (\d+) has an error, so ([A-Za-z_]\w*) has no value$/i
const DAY_FIRST_DATE_RE = /^dates are month\/day\/year: (\S+)$/i
const INVALID_DATE_RE = /^invalid date: (\S+)$/i
const SHORT_YEAR_ERROR_RE = /^date with a short year: (\S+)$/i
const DIVIDE_BY_ZERO_RE = /can't divide by zero/i
const NOT_A_NUMBER_RE = /not a finite number/i
// Unit-aware math (engine quantity.ts / quantify.ts, design §9)
const UNIT_MISMATCH_RE = /^unit mismatch: (.+?) (?:\+|-|%|vs|×|\/) (.+)$/i
const NEEDS_UNIT_RE = /^needs a unit: (\S+) \((.+)\)$/i
const TIME_NEEDS_UNIT_RE = /^time needs a unit: (\S+) \((.+)\)$/i
const TOO_MANY_DIGITS_RE = /^too many digits to calculate exactly: (\S+)$/i
const UNIT_WITHOUT_NUMBER_RE = /^unit without a number: (.+)$/i
// The spelling may hold spaces: `mb per s`
const AMBIGUOUS_UNIT_RE = /^ambiguous unit: (.+?) \((\S+) ([^,]+), (\S+) (.+)\)$/i
const CALENDAR_UNITS_RE = /^calendar units: (\S+) and (\S+)$/i
const TEMPERATURE_RE = /^temperature arithmetic/i
const NO_UNIT_FOR_RE = /^no unit for (.+)$/i
const MONEY_RE = /^money arithmetic: (.+)$/i
const NUMBER_PER_UNIT_RE = /^number divided by a unit/i
const NO_UNIT_TO_CONVERT_RE = /^no unit to convert: (\S+) to (.+)$/i
const CONVERSION_POSITION_RE = /^conversion must end the line/i
const MEASUREMENT_IN_FUNCTION_RE = /^measurement in a function: (\S+)$/i
const MEASUREMENT_AS_NUMBER_RE = /^measurement used as a plain number/i
const CONDITION_RE = /^measurement as a condition: (.+)$/i
const CONVERSION_TWICE_RE = /^conversion of a conversion/i
const ABSOLUTE_ZERO_RE = /^below absolute zero: (.+)$/i
const DAYS_TIMES_24_RE = /^days times 24/i
const DAYS_OVER_7_RE = /^days divided by 7/i

/** A spelling of `word` in another case that is a unit (`w` → `W`), or null */
function otherCase(word: string): string | null {
  const capital = word.charAt(0).toUpperCase() + word.slice(1).toLowerCase()
  for (const candidate of [word.toUpperCase(), word.toLowerCase(), capital]) {
    if (candidate === word) continue
    try {
      if (resolveUnit(candidate)) return candidate
    } catch {
      // an ambiguous spelling is no suggestion
    }
  }
  return null
}
const UNIT_POWER_RE = /^unit power/i
const SIDE_BY_SIDE_RE = /^units side by side: (\S+) (\S+)$/i
const INCOMPATIBLE_NAMED_RE = /^incompatible units: (.+) to (.+)$/i
/** Glued, these letters scale a number (`10M`); spaced, they are no unit */
const SI_LETTERS = new Set(['k', 'K', 'M', 'G'])
const CLOCK_WORDS: Record<string, string> = { ms: 'milliseconds', s: 'seconds', min: 'minutes', h: 'hours', day: 'days', week: 'weeks' }
const TIME_UNIT_WORDS = new Set(['s', 'min', 'h', 'day', 'days', 'week', 'weeks', 'month', 'months', 'year', 'years', 'hour', 'hours'])

/** `km, m` → `km and m`; `a, b, c` → `a, b and c` */
function andList(list: string): string {
  const items = list.split(/,\s*/)
  return items.length < 2 ? items[0] : `${items.slice(0, -1).join(', ')} and ${items[items.length - 1]}`
}

const TIME_WORDS: Record<string, string> = { ms: 'millisecond', s: 'second', min: 'minute', h: 'hour' }
/** `megabits/s` → `megabits per second`, `kilobytes/h` → `kilobytes per hour` */
const perTime = (text: string) => text.replace(/\/(\w+)$/, (_, unit: string) => ` per ${TIME_WORDS[unit] ?? unit}`)

/** The wording for the unit-aware math refusals (design §9); null for any other message */
function describeUnitError(error: string, raw: string): ErrorDescription | null {
  const mismatch = error.match(UNIT_MISMATCH_RE)
  if (mismatch) {
    const [, a, b] = mismatch
    const rate = a.includes('/') !== b.includes('/')
    return {
      reason: `${a} and ${b} measure different things`,
      nextStep: rate
        ? "A rate and an amount can't be added. Multiply the rate by a time first, as in $25/h × 40 h."
        : 'Add, subtract or compare measurements of one kind, such as km and m.',
      token: null,
    }
  }
  const tooManyDigits = error.match(TOO_MANY_DIGITS_RE)
  if (tooManyDigits) {
    return {
      reason: 'Too many digits to calculate exactly',
      nextStep: `JotCalc keeps 15 significant digits. Round ${tooManyDigits[1]} to 15 digits or fewer.`,
      token: null,
    }
  }
  const timeNeeds = error.match(TIME_NEEDS_UNIT_RE)
  if (timeNeeds) {
    const [, n, unit] = timeNeeds
    return {
      // + −, comparisons, min / max and % all refuse it (ADR-018 addenda)
      reason: `${n} has no unit, and a time won't guess one`,
      nextStep: `Give ${n} a unit, as in ${n} ${unit}.`,
      token: null,
    }
  }
  const needs = error.match(NEEDS_UNIT_RE)
  if (needs) {
    const [, n, units] = needs
    return {
      reason: `${n} has no unit, and this line uses ${andList(units)}`,
      nextStep: `Write the unit after ${n}, as in ${n} ${units.split(/,\s*/)[0]}.`,
      token: null,
    }
  }
  const bare = error.match(UNIT_WITHOUT_NUMBER_RE)
  if (bare) {
    return {
      reason: `${bare[1]} needs a number in front of it`,
      nextStep: `Write a number before the unit, as in 1 ${bare[1]}.`,
      token: tokenOnLine(bare[1], raw),
    }
  }
  const ambiguous = error.match(AMBIGUOUS_UNIT_RE)
  if (ambiguous) {
    const [, word, first, firstName, second, secondName] = ambiguous
    const readings = [
      [first, firstName],
      [second, secondName],
    ]
    // A bit rate: `Mbps`, or a bit symbol over a time (`Pb/s`, `kbit/h`)
    const bits = readings.find(([symbol]) => /(?:bps|b(?:it)?\/\S+)$/.test(symbol))
    const bytes = readings.find(([symbol]) => /B\/\S+$/.test(symbol))
    let nextStep = `Write ${first} or ${second}: the case of the letters decides.`
    if (first === '°C' || second === '°C') nextStep = 'Write C or °C for Celsius, or cup for cups.'
    if (bits && bytes) {
      const bitsWord = bits[1].replace(/\/\S+$/, '')
      const bytesWord = bytes[1].replace(/\/\S+$/, '')
      // Lowercase `mbps` is megabits (ADR-019); no other lowercase rate is
      const spellings = !/bps$/.test(bits[0]) || bits[0].toLowerCase() === bits[0] ? bits[0] : `${bits[0].toLowerCase()} or ${bits[0]}`
      nextStep = `Write ${spellings} for ${bitsWord}, or ${bytes[0]} for ${bytesWord}.`
    }
    return {
      reason: `${word} could be ${first} (${perTime(firstName)}) or ${second} (${perTime(secondName)})`,
      nextStep,
      token: tokenOnLine(word, raw),
    }
  }
  const calendar = error.match(CALENDAR_UNITS_RE)
  if (calendar) {
    return {
      reason: `A ${calendar[1]} has no fixed number of ${CLOCK_WORDS[calendar[2]] ?? 'days'}`,
      nextStep:
        'Convert months and years to each other, or work in days and hours. For an hourly figure from a salary, divide by the hours you mean, as in $60,000 / 2080 h.',
      token: null,
    }
  }
  if (TEMPERATURE_RE.test(error)) {
    return {
      reason: 'Temperatures can only be converted, compared or moved by plain degrees',
      nextStep: 'Convert with to (100 °F to C), or add plain degrees (100 °F + 5).',
      token: null,
    }
  }
  const noUnit = error.match(NO_UNIT_FOR_RE)
  if (noUnit) {
    return {
      reason: `JotCalc has no unit for ${noUnit[1].replace(/·/g, ' × ').replace(/\//g, ' / ')}`,
      nextStep: 'Multiply or divide a measurement by a plain number, or combine units that make a known one (km / h, kW × h).',
      token: null,
    }
  }
  const money = error.match(MONEY_RE)
  if (money) return describeMoneyError(money[1])
  if (NUMBER_PER_UNIT_RE.test(error)) {
    return {
      reason: "A number can't be divided by a measurement",
      nextStep: 'Divide the measurement instead (10 kg / 2), or bracket the number first: (10 / 3) m.',
      token: null,
    }
  }
  const noUnitToConvert = error.match(NO_UNIT_TO_CONVERT_RE)
  if (noUnitToConvert) {
    const [, n, target] = noUnitToConvert
    return {
      reason: `${n} has no unit to convert to ${target}`,
      nextStep: `Write its unit: ${n} in to ${target} for inches, or just ${n} ${target}.`,
      token: null,
    }
  }
  if (CONVERSION_POSITION_RE.test(error)) {
    return {
      reason: 'A conversion has to end the line',
      nextStep: 'Move it to the end, as in 5 km / 1000 to m.',
      token: null,
    }
  }
  const inFunction = error.match(MEASUREMENT_IN_FUNCTION_RE)
  if (inFunction) {
    return {
      reason: `${inFunction[1]} can't take a measurement`,
      nextStep: 'Use the number without its unit, or convert the measurement first.',
      token: tokenOnLine(inFunction[1], raw),
    }
  }
  if (CONVERSION_TWICE_RE.test(error)) {
    return {
      reason: 'A line can convert only once',
      nextStep: 'Keep the last conversion, as in 1 kg in mg.',
      token: null,
    }
  }
  if (DAYS_TIMES_24_RE.test(error)) {
    return {
      reason: 'A day count times 24 is still in days',
      nextStep: 'To get hours, convert it instead, as in d to h.',
      token: null,
    }
  }
  if (DAYS_OVER_7_RE.test(error)) {
    return {
      reason: 'A day count divided by 7 is still in days',
      nextStep: 'To get weeks, convert it instead, as in d to weeks.',
      token: null,
    }
  }
  const absoluteZero = error.match(ABSOLUTE_ZERO_RE)
  if (absoluteZero) {
    return {
      reason: `${absoluteZero[1]} is below absolute zero`,
      nextStep: 'Nothing is colder than 0 K (-273.15 °C, -459.67 °F). Check the number and the scale.',
      token: null,
    }
  }
  const condition = error.match(CONDITION_RE)
  if (condition) {
    return {
      reason: "A measurement can't be true or false",
      nextStep: `Compare it instead, as in x > 0 ${condition[1]}.`,
      token: null,
    }
  }
  if (MEASUREMENT_AS_NUMBER_RE.test(error)) {
    return {
      reason: 'This uses a measurement where JotCalc needs a plain number',
      nextStep: 'Remove the unit, or convert the measurement first.',
      token: null,
    }
  }
  if (UNIT_POWER_RE.test(error)) {
    return {
      reason: 'A measurement can only be squared or cubed',
      nextStep: 'Use ^2 or ^3, or remove the unit.',
      token: null,
    }
  }
  const sideBySide = error.match(SIDE_BY_SIDE_RE)
  if (sideBySide) {
    return {
      reason: `${sideBySide[1]} and ${sideBySide[2]} can't be written side by side`,
      nextStep: 'Write measurements of one kind together (5 ft 3 in), or put + or × between them.',
      token: null,
    }
  }
  // A rate converted to a bare period (`$25/h to week`) says how to change the
  // period; every other incompatible pair keeps the generic wording below,
  // which the summary and e2e tests pin
  const incompatible = error.match(INCOMPATIBLE_NAMED_RE)
  if (incompatible) {
    const [, from, to] = incompatible
    if (from.includes('/') && !to.includes('/') && TIME_UNIT_WORDS.has(to)) {
      return {
        reason: `${from} can't be converted to ${to}`,
        nextStep: `To change the period of a rate, write to /${to}.`,
        token: null,
      }
    }
  }
  return null
}

/** `Money arithmetic: …` worded by what was tried */
function describeMoneyError(detail: string): ErrorDescription {
  if (/^number \//i.test(detail)) {
    return {
      reason: "A number can't be divided by an amount of money",
      nextStep: 'Divide the amount instead ($4 / 2), or divide two amounts for a ratio ($100 / $4).',
      token: null,
    }
  }
  if (/× computed time$/.test(detail)) {
    return {
      reason: "JotCalc can't tell what period this amount is per",
      nextStep: 'Write the rate, as in $30/h × t, or multiply by a typed time, as in $30 × 4 days.',
      token: null,
    }
  }
  const before = detail.match(/^\S+ before (\S+)$/)
  if (before) {
    return {
      reason: `This amount is already in ${before[1]}`,
      nextStep: 'Convert it instead, as in rate in USD.',
      token: null,
    }
  }
  if (/^[A-Z]{3,6} × [A-Z]{3,6}$/.test(detail)) {
    return {
      reason: "Two amounts of money can't be multiplied",
      nextStep: 'Multiply an amount by a plain number, as in $5 × 3.',
      token: null,
    }
  }
  return {
    reason: `JotCalc has no unit for ${detail}`,
    nextStep:
      'Money can be divided by a time to make a rate ($1,000 / 40 h) or by a measurement to make a price ($10 / 2.5 kg), and a rate or price multiplied by what it is per ($25/h × 40 h).',
    token: null,
  }
}

const LINE_REF_RE = /^line([1-9]\d*)$/

/** The parts of a sheet line result `describeError` reads (`LineResult` fits). */
export type SheetLine = { line: number; type: string; error?: string }

/**
 * `lineN` that the engine could not resolve names a line that failed, has no
 * value, or is not there at all. Null when `name` is not a line reference or
 * the sheet was not given.
 */
function describeLineRef(name: string, sheet: readonly SheetLine[] | undefined): ErrorDescription | null {
  const match = name.match(LINE_REF_RE)
  if (!match || !sheet) return null
  const number = Number(match[1])
  const target = sheet.find((line) => line.line === number)
  if (!target) {
    return {
      reason: `There is no line ${number}`,
      nextStep: `Replace ${name} with the number of a line that shows a value.`,
      token: null,
    }
  }
  if (target.error) {
    return {
      reason: `Line ${number} has an error, so this can't use it`,
      nextStep: `Fix line ${number}, or replace ${name} with a number.`,
      token: null,
    }
  }
  return {
    reason: `Line ${number} has no value, so this can't use it`,
    nextStep: `Point ${name} at a line that shows a value, or replace it with a number.`,
    token: null,
  }
}

/** A token is only worth underlining if it is actually on the line. */
function tokenOnLine(token: string, raw: string): string | null {
  return raw.includes(token) ? token : null
}

/**
 * @param sheet the sheet's line results, when known: a `lineN` the engine
 *   could not resolve is then worded by what that line is (failed, no value,
 *   not there) rather than as an undefined name.
 */
export function describeError(error: string, raw: string, sheet?: readonly SheetLine[]): ErrorDescription {
  const undefinedName = error.match(UNDEFINED_RE)
  if (undefinedName) {
    const name = undefinedName[1]
    // `line0`: what a reference becomes when the line it named is deleted
    // (lib/lineRefs.ts). Line numbers start at 1, so it names nothing.
    if (name === DELETED_LINE_REF) {
      return {
        reason: 'The line this referred to was deleted',
        nextStep: `Replace ${DELETED_LINE_REF} with another line number, a name or a number.`,
        token: tokenOnLine(name, raw),
      }
    }
    const lineRef = describeLineRef(name, sheet)
    if (lineRef) return { ...lineRef, token: tokenOnLine(name, raw) }
    return {
      reason: `${name} is not defined`,
      nextStep: 'Give it a value on an earlier line, or replace it with a number.',
      token: tokenOnLine(name, raw),
    }
  }
  // The name's assignment failed (engine `lineErrorMessage`), worded like N4
  const nameLineError = error.match(NAME_LINE_ERROR_RE)
  if (nameLineError) {
    const [, number, name] = nameLineError
    return {
      reason: `Line ${number} has an error, so this can't use ${name}`,
      nextStep: `Fix line ${number}, or replace ${name} with a number.`,
      token: tokenOnLine(name, raw),
    }
  }
  const unknownUnit = error.match(UNKNOWN_UNIT_RE)
  if (unknownUnit) {
    const unit = unknownUnit[1]
    if (unit === 'per') {
      return {
        reason: 'per needs a unit after it',
        nextStep: 'Write per followed by a unit, as in $25 per hour.',
        token: tokenOnLine(unit, raw),
      }
    }
    const suggestion = SI_LETTERS.has(unit) ? null : otherCase(unit)
    return {
      reason: `${unit} is not a unit JotCalc knows`,
      nextStep: SI_LETTERS.has(unit)
        ? 'For thousands, millions or billions, write the letter right after the number, as in 10M.'
        : suggestion
          ? `Unit symbols are case-sensitive: write ${suggestion}.`
          : 'Check the spelling of the unit.',
      token: tokenOnLine(unit, raw),
    }
  }
  const noRate = error.match(NO_RATE_RE)
  if (noRate) {
    const symbol = noRate[1]
    return {
      reason: `There is no exchange rate for ${symbol}`,
      nextStep: 'Refresh the exchange rates, or check the connection.',
      token: tokenOnLine(symbol, raw),
    }
  }
  if (DATE_ARITHMETIC_RE.test(error)) {
    return {
      reason: 'Add days, weeks, months or years to a date',
      nextStep: 'For example start + 6 weeks. To count the days between two dates, use diffDays(a, b).',
      token: null,
    }
  }
  if (PERCENT_ARITHMETIC_RE.test(error)) {
    return {
      reason: "A number can't be taken from a percent",
      nextStep: 'Put the amount first to take a percent off it, as in 100 - 20%.',
      token: null,
    }
  }
  const ambiguousComma = error.match(AMBIGUOUS_COMMA_RE)
  if (ambiguousComma) {
    return {
      reason: 'A comma before three digits could be a separator or part of the number',
      nextStep: `Write ${ambiguousComma[1]} to keep the numbers separate, or ${ambiguousComma[2]} if the comma groups thousands.`,
      token: null,
    }
  }
  // `max(12,45, 1)`: the call separates arguments with `, `, and this comma
  // between digits cannot group thousands either
  const misplacedComma = error.match(MISPLACED_COMMA_RE)
  if (misplacedComma) {
    return {
      reason: "A comma between digits here can't be a thousands separator",
      nextStep: `Write ${misplacedComma[1]} for separate numbers, or ${misplacedComma[2]} for one number.`,
      token: null,
    }
  }
  const dayFirst = error.match(DAY_FIRST_DATE_RE)
  if (dayFirst) {
    return {
      reason: 'Dates are month/day/year',
      nextStep: `${dayFirst[1]} is not a month/day/year date. Put the month first, or write the month's name, as in 25 Dec 2026.`,
      token: tokenOnLine(dayFirst[1], raw),
    }
  }
  const invalidDate = error.match(INVALID_DATE_RE)
  if (invalidDate) {
    return {
      reason: `${invalidDate[1]} is not a date on the calendar`,
      nextStep: 'Check the day and the month: that month does not have that day.',
      token: tokenOnLine(invalidDate[1], raw),
    }
  }
  // `12/25/202`: a date whose year is cut short, refused rather than divided
  const shortYear = error.match(SHORT_YEAR_ERROR_RE)
  if (shortYear) {
    return {
      reason: 'This looks like a date with a short year',
      nextStep: 'Write the year in full (12/25/2026), or put spaces around / to divide.',
      token: tokenOnLine(shortYear[1], raw),
    }
  }
  if (DIVIDE_BY_ZERO_RE.test(error)) {
    return {
      reason: "Can't divide by zero",
      nextStep: 'Check the number after / or %: it is zero here.',
      token: null,
    }
  }
  if (NOT_A_NUMBER_RE.test(error)) {
    return {
      reason: 'The result is not a number JotCalc can show',
      nextStep: 'It is infinite or undefined. Check for a number that is too large, or a square root or logarithm of a negative number.',
      token: null,
    }
  }
  const unitError = describeUnitError(error, raw)
  if (unitError) return unitError
  if (INCOMPATIBLE_RE.test(error)) {
    return {
      reason: "Those units can't be converted",
      nextStep: 'Convert between units of the same kind.',
      token: null,
    }
  }
  if (PARSE_RE.test(error)) {
    return {
      reason: "JotCalc can't read this line",
      nextStep:
        'Check for a missing number, operator or bracket, or start the line with // to make it a note.',
      token: null,
    }
  }
  return {
    reason: "JotCalc can't work this out",
    nextStep: 'Rewrite it as a calculation, or start the line with // to make it a note.',
    token: null,
  }
}

export type PendingLineInput = {
  error?: string
  /** The caret (and any selection) is on this line */
  isCaretLine: boolean
  editorFocused: boolean
}

/**
 * Still-typing rule. A line with an error is "pending" (a muted `…`, no error
 * text, no underline, no Issues entry) while the caret is on it in a focused
 * editor: every line is incomplete until it is finished, so the line you are
 * on never reports an error. It shows as an error once the caret leaves it.
 * No timers: the answer depends only on the arguments.
 */
export function isPendingLine(input: PendingLineInput): boolean {
  const { error, isCaretLine, editorFocused } = input
  return Boolean(error) && isCaretLine && editorFocused
}
