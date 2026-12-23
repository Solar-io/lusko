import Decimal from 'decimal.js'
import type { LineResult } from '../modules/engine/types'
import { formatApproximate, formatCurrency, formatNumber, needsScientific, splitAssignment } from '../modules/engine/evaluate'
import { CRYPTO_SYMBOLS, CURRENCY_SYMBOLS, isFiat } from '../modules/engine/currencyRates'
import { CURRENCY_NAMES, formatUnitTotal, isUnitWord } from '../modules/engine/units'
import { describeError } from './errorWording'

/**
 * Summary-panel data (S1-S3), derived from the engine's line results.
 *
 * Totals are grouped by unit identity, `unitKey` (ADR-20260930-023), and
 * never converted: `48 in` and `48 inches` add into one total, and every
 * clock time adds under `time`. This module adds up `magnitude`, the number
 * each line actually displays (seconds for `time`).
 */

/** `unit` is the grouping key (`in`, `USD`, `time`); `formatTotal` gives its label */
export type UnitTotal = { unit: string | null; sum: number; count: number }

/** The unit a line totals under: its `unitKey`, else its unit, else none */
function totalKey(line: LineResult): string | null {
  return line.unitKey ?? line.unit ?? null
}

export type SectionSummary = {
  /** 1-based line number of the `##` heading */
  line: number
  name: string
  totals: UnitTotal[]
  /**
   * Whole-number percentage of the sheet total in its primary unit (the unit
   * with the most values); null when the section has no value in that unit or
   * the sheet sums to zero in it
   */
  share: number | null
}

export type Issue = { line: number; reason: string; nextStep: string }

export type SheetSummary = {
  totals: UnitTotal[]
  valueCount: number
  sectionCount: number
  /**
   * Clean lines with a unit but nothing to add: temperatures, speeds, data
   * rates, money rates and prices (ADR-20260930-023 addendum). They are never
   * totalled; a sheet of only these says so instead of "No values yet."
   */
  readingCount: number
  skippedCount: number
  sections: SectionSummary[]
  issues: Issue[]
}

/** A line counts towards totals iff it is a clean calculation with a number to add. */
export function isValueLine(line: LineResult): line is LineResult & { magnitude: number } {
  return (
    line.type === 'calc' &&
    !line.error &&
    typeof line.magnitude === 'number' &&
    Number.isFinite(line.magnitude)
  )
}

/** A name the sheet gives a value: a variable it assigns, or `lineN` */
const REFERENCE = '[A-Za-z_][A-Za-z0-9_]*'
/** A conversion target: a unit or currency word or symbol, one or two words, no arithmetic */
const TARGET = "[A-Za-z€$£¥°µ][A-Za-z0-9€$£¥°µ²³/'\"]*(?:\\s+[A-Za-z][A-Za-z0-9²³]*)?"
const BARE_REFERENCE_RE = new RegExp(`^\\(?\\s*(${REFERENCE})\\s*\\)?$`)
const CONVERSION_RE = new RegExp(`^\\(?\\s*(${REFERENCE})\\s*\\)?\\s+(?:in|to|as)\\s+${TARGET}$`)
const LINE_REF_RE = /^line\d+$/

/** The names a sheet assigns (`hotel = ...`), as the engine reads an assignment. */
export function assignedNames(lines: readonly LineResult[]): Set<string> {
  const names = new Set<string>()
  for (const line of lines) {
    const name = assignedName(line)
    if (name !== null) names.add(name)
  }
  return names
}

/**
 * True when a line only restates another line (ADR-20260930-004): its
 * expression is a bare reference to another line's value (`stay`, `line3`),
 * or a pure conversion of one (`hotel in USD`, `line3 to cm`), with or
 * without a name of its own (`again = stay`). Such a line shows the same
 * amount again, so adding it to a total would count that amount twice.
 * A line that computes anything new (`rent × 12`, `line200 + 1`) is not one.
 *
 * @param names the sheet's assigned names (`assignedNames`); a bare word
 *   that is not one of them (a currency word such as `BTC`) is not a reference.
 */
export function isRestatement(line: LineResult, names: ReadonlySet<string>): boolean {
  if (line.type !== 'calc') return false
  const expression = expressionOf(line).trim()
  const match = expression.match(BARE_REFERENCE_RE) ?? expression.match(CONVERSION_RE)
  if (!match) return false
  const name = match[1]
  return LINE_REF_RE.test(name) || names.has(name)
}

/**
 * A name in an expression that refers to a line: a whole identifier, not part
 * of a number (`1e5`) or a longer word, and not a function call (`max(`)
 */
const REFERENCE_RE = /(?<![A-Za-z0-9_.])[A-Za-z_][A-Za-z0-9_]*(?![A-Za-z0-9_]|\s*\()/g

/**
 * The expression a line evaluates: the text after `name =`, or the whole
 * line. `a == 1` assigns nothing, so it is all expression (engine
 * `splitAssignment`).
 */
function expressionOf(line: LineResult): string {
  return splitAssignment(line.raw)?.expr ?? line.raw
}

/** The name a line assigns (`hotel = ...` gives `hotel`), as the engine reads it */
function assignedName(line: LineResult): string | null {
  if (line.type !== 'calc') return null
  return splitAssignment(line.raw)?.name ?? null
}

/**
 * 1-based numbers of the lines that build on another value line
 * (ADR-20260930-016): a clean value line, not itself a restatement, that
 * names another line with a value (one `isValueLine` accepts), by its
 * assigned name or as `lineN`. `total = rent + food`, `tax = price × 8%`
 * and `x = usd × 2` (where `usd = stay in USD`) build up; `$100 + vat` with
 * `vat = 20%` does not (a percent line has no value to add), and neither
 * does a line that only names a date or nothing at all. A restatement
 * (`stay in USD`) and a line with an error build on nothing.
 *
 * A name points at its nearest assignment above the line, or, with none
 * above, at its first one below (ADR-20260930-013). Only whole identifiers
 * match (`rates` does not name `rate`), and a name followed by `(` is a
 * function call, not a reference (`max(1, 2)` with a `max = $5` line).
 *
 * @param names the sheet's assigned names (`assignedNames`)
 */
export function buildingLines(lines: readonly LineResult[], names: ReadonlySet<string>): Set<number> {
  const building = new Set<number>()
  for (const [line, targets] of valueReferences(lines, names)) {
    const result = lines.find((l) => l.line === line)
    if (result !== undefined && !isRestatement(result, names) && targets.length > 0) building.add(line)
  }
  return building
}

/**
 * For each clean value line, the value lines its expression names (by
 * assigned name or `lineN`), in order of appearance. A name points at its
 * nearest assignment above the line, or, with none above, at its first one
 * below (ADR-20260930-013).
 */
function valueReferences(lines: readonly LineResult[], names: ReadonlySet<string>): Map<number, number[]> {
  const assignments = new Map<string, number[]>()
  const byNumber = new Map<number, LineResult>()
  for (const line of lines) {
    byNumber.set(line.line, line)
    const name = assignedName(line)
    if (name === null) continue
    const at = assignments.get(name)
    if (at) at.push(line.line)
    else assignments.set(name, [line.line])
  }

  const references = new Map<number, number[]>()
  for (const line of lines) {
    if (!isValueLine(line)) continue
    const targets: number[] = []
    const expression = expressionOf(line)
    for (const match of expression.matchAll(REFERENCE_RE)) {
      const word = match[0]
      if (isUnitPosition(expression, match.index ?? 0, word)) continue
      let target: number | undefined
      if (LINE_REF_RE.test(word)) {
        target = Number(word.slice(4))
      } else if (names.has(word)) {
        const at = (assignments.get(word) ?? []).filter((n) => n !== line.line)
        target = at.filter((n) => n < line.line).pop() ?? at.find((n) => n > line.line)
      }
      const referenced = target === undefined ? undefined : byNumber.get(target)
      if (target !== undefined && referenced !== undefined && target !== line.line && isValueLine(referenced)) {
        targets.push(target)
      }
    }
    references.set(line.line, targets)
  }
  return references
}

/**
 * 1-based numbers of the value lines whose value a later line uses. Such a
 * line counts only through the line that uses it, so totals leave it out:
 * `$612`, `$270` and `total = flights + food` add up to 882, once. A
 * restatement of a used line (`usd = stay in USD`) passes the use on to the
 * line it restates, so `stay` is not counted next to `x = usd * 2`.
 */
export function usedLines(lines: readonly LineResult[], names: ReadonlySet<string>): Set<number> {
  const references = valueReferences(lines, names)
  const byNumber = new Map(lines.map((line) => [line.line, line]))
  const used = new Set<number>()
  const visit = (line: number) => {
    if (used.has(line)) return
    used.add(line)
    const result = byNumber.get(line)
    if (result !== undefined && isRestatement(result, names)) {
      for (const target of references.get(line) ?? []) visit(target)
    }
  }
  for (const [line, targets] of references) {
    const result = byNumber.get(line)
    if (result === undefined || isRestatement(result, names)) continue
    for (const target of targets) visit(target)
  }
  return used
}

/**
 * True when `word` at `at` is a unit, not a name: right after a number
 * (`3 h`, `100 km`) or the target that ends a conversion (`… in m`). The
 * engine reads it so even when the sheet has a variable of that name.
 */
function isUnitPosition(expression: string, at: number, word: string): boolean {
  if (!isUnitWord(word)) return false
  const before = expression.slice(0, at)
  if (/\d\s*$/.test(before)) return true
  return /\s(?:to|in|as)\s+$/i.test(before) && expression.slice(at + word.length).trim() === ''
}

/** `##`, `###`, ... start a section; a single `#` is the sheet title. */
export function isSectionHeading(line: LineResult): boolean {
  return line.type === 'heading' && line.raw.trimStart().startsWith('##')
}

/**
 * Per-unit sums, largest `count` first; units with the same count keep the
 * order they first appear in.
 */
export function totalsByUnit(lines: readonly LineResult[]): UnitTotal[] {
  // Each sum is kept in decimal on every magnitude's shortest form, so rows
  // of 0.1 kg, 0.2 kg and -0.3 kg total 0 kg, not 5.55112e-17 kg (QA
  // 2026-10-01)
  const byUnit = new Map<string | null, { unit: string | null; sum: Decimal; count: number }>()
  for (const line of lines) {
    if (!isValueLine(line)) continue
    const unit = totalKey(line)
    const entry = byUnit.get(unit)
    if (entry) {
      entry.sum = entry.sum.plus(new Decimal(line.magnitude))
      entry.count += 1
    } else {
      byUnit.set(unit, { unit, sum: new Decimal(line.magnitude), count: 1 })
    }
  }
  // Array.prototype.sort is stable, so first-appearance order breaks ties.
  return Array.from(byUnit.values(), ({ unit, sum, count }) => ({ unit, sum: sum.toNumber(), count })).sort(
    (a, b) => b.count - a.count,
  )
}

/**
 * @param lines       engine results, one per document line
 * @param pendingLine 1-based number of the line still being typed (see
 *                    `isPendingLine`), or null. It is neither an issue nor skipped.
 */
export function deriveSummary(lines: readonly LineResult[], pendingLine: number | null): SheetSummary {
  // Restatements (ADR-20260930-004) are never counted. They still appear as
  // issues if they fail; so do unitless lines, which only leave the totals.
  const names = assignedNames(lines)
  // A value line a later line uses counts only through that line: adding
  // `rent`, `food` and `total = rent + food` would count the same money twice.
  const used = usedLines(lines, names)
  const isCounted = (line: LineResult) => !isRestatement(line, names) && !used.has(line.line)
  // In a sheet with any counted value in a unit, unitless numbers are helper
  // inputs (`nights = 6`, `travelers = 2`) and are left out too
  // (ADR-20260930-004, addendum). A sheet of plain numbers totals them.
  const sheetHasUnits = lines.some((line) => isCounted(line) && isValueLine(line) && totalKey(line) !== null)
  const counts = (line: LineResult) =>
    isCounted(line) && !(sheetHasUnits && isValueLine(line) && totalKey(line) === null)
  const counted = totalsByUnit(lines.filter(counts))
  const valueCount = counted.reduce((n, total) => n + total.count, 0)
  const totals = counted

  const issues: Issue[] = []
  type Group = { line: number; name: string; members: LineResult[] }
  const groups: Group[] = []
  let current: Group | null = null

  for (const line of lines) {
    if (line.type === 'heading') {
      if (isSectionHeading(line)) {
        current = {
          line: line.line,
          name: line.raw.replace(/^\s*#+\s*/, '').trim() || `Section ${line.line}`,
          members: [],
        }
        groups.push(current)
      } else {
        // A `#` title belongs to no section and ends the one before it.
        current = null
      }
      continue
    }
    if (line.error && line.line !== pendingLine) {
      const { reason, nextStep } = describeError(line.error, line.raw, lines)
      issues.push({ line: line.line, reason, nextStep })
    }
    if (current && counts(line)) current.members.push(line)
  }

  // Shares are taken in the sheet's primary unit: the one with the most value
  // lines, ties going to the first to appear (`totals` is already in that
  // order). A unitless line or a line in another unit no longer blanks them.
  const primary = totals[0] ?? null
  const sections: SectionSummary[] = groups.map((group) => {
    const sectionTotals = totalsByUnit(group.members)
    const inPrimary = primary ? sectionTotals.find((total) => total.unit === primary.unit) : undefined
    const share =
      primary !== null && primary.sum !== 0 && inPrimary !== undefined
        ? Math.round((inPrimary.sum / primary.sum) * 100)
        : null
    return { line: group.line, name: group.name, totals: sectionTotals, share }
  })

  const readingCount = lines.filter(
    (line) =>
      line.type === 'calc' &&
      !line.error &&
      line.magnitude === undefined &&
      line.unitKey !== undefined &&
      line.kind === 'number' &&
      isCounted(line),
  ).length

  return {
    totals,
    valueCount,
    readingCount,
    sectionCount: sections.length,
    skippedCount: issues.length,
    sections,
    issues,
  }
}

/** Why a sheet of only temperatures, speeds or rates shows no TOTAL (ADR-20260930-023 addendum) */
export const NOT_ADDED_CAPTION =
  "These lines are readings or rates, such as °F, km/h or $/h, so JotCalc doesn't add them up."

const plural = (count: number, one: string, many: string) => `${count} ${count === 1 ? one : many}`

/**
 * The line under the summary total (S1, plan 1.8):
 * "8 values in 3 sections. 1 line skipped." Parts that would read zero are
 * left out, and a sheet that mixes units says why it has more than one total.
 */
export function summaryCaption(summary: SheetSummary): string {
  const parts: string[] = []
  if (summary.valueCount === 0) parts.push(summary.readingCount > 0 ? NOT_ADDED_CAPTION : 'No values yet.')
  else if (summary.sectionCount === 0) parts.push(`${plural(summary.valueCount, 'value', 'values')}.`)
  else {
    parts.push(
      `${plural(summary.valueCount, 'value', 'values')} in ${plural(summary.sectionCount, 'section', 'sections')}.`,
    )
  }
  if (summary.skippedCount > 0) parts.push(`${plural(summary.skippedCount, 'line', 'lines')} skipped.`)
  if (summary.totals.length > 1) parts.push('Units differ, so they are totalled separately.')
  return parts.join(' ')
}

// The engine's own test for a currency word (evaluate.ts `SYMBOL_WORD_RE`):
// whole word, any case. A line it matches is valued through the rate table.
const RATE_WORD_RE = new RegExp(`\\b(${[...CURRENCY_SYMBOLS, ...Object.keys(CURRENCY_NAMES)].join('|')})\\b`, 'i')

/**
 * True when some calculation in the sheet goes through the exchange rates
 * (B3): a currency or crypto word such as `0.5 BTC`, `138 EUR` or `in USD`.
 * The symbols `$ € £` are not conversions; they only name the unit.
 * Headings, notes and labels are never evaluated, so they do not count.
 */
export function sheetUsesRates(content: string): boolean {
  return calculationLines(content).some((text) => RATE_WORD_RE.test(text))
}

// The same test for coins only: their symbols and spelled-out names
// (`btc`, `bitcoin`, `eth`, `ether`), from the engine's own vocabulary.
const COIN_WORD_RE = new RegExp(
  `\\b(${[
    ...CRYPTO_SYMBOLS,
    ...Object.entries(CURRENCY_NAMES)
      .filter(([, code]) => CRYPTO_SYMBOLS.includes(code))
      .map(([name]) => name),
  ].join('|')})\\b`,
  'i',
)

/**
 * True when some calculation in the sheet names a coin, whose prices come
 * from CoinGecko. Sheets with only currencies like `$` or `EUR` do not.
 */
export function sheetUsesCoins(content: string): boolean {
  return calculationLines(content).some((text) => COIN_WORD_RE.test(text))
}

function calculationLines(content: string): string[] {
  return content
    .split('\n')
    .map((line) => line.trim())
    .filter((text) => !(text === '' || text.startsWith('//') || text.startsWith('#') || text.endsWith(':')))
}

/**
 * The decimals a fiat sum needs to be shown exactly: at least the 2 cents,
 * more when a row added sub-cent digits (`0.0064` × 3 is `0.0192`). Each row's
 * `magnitude` is rounded to the digits it shows (ADR-20260930-017), so the sum
 * of the rows ends after finitely many decimals; float noise past 15
 * significant digits is not one of them.
 */
function fiatDecimals(sum: number): number {
  const clean = Number(sum.toPrecision(15))
  for (let decimals = 2; decimals < 20; decimals += 1) {
    if (Number(clean.toFixed(decimals)) === clean) return decimals
  }
  return 20
}

/**
 * A total as it is shown. Fiat shows cents, or every sub-cent digit the rows
 * added, so a TOTAL never disagrees with its rows: three rows of 0.0064 total
 * 0.0192, and 3.33 × 3 + 0.0064 totals 9.9964, not 10.00 (ADR-20260930-017
 * addendum); below 1e-9 the engine's scientific form is kept. A clock time
 * is a composite (`1 h 30 min`, ADR-20260930-025). Everything else, coins
 * included, uses the engine's number format with the unit's label
 * (`4 months`, `96 in`, ADR-20260930-023).
 */
export function formatTotal(total: UnitTotal, locale = 'en-US'): { number: string; unit: string | null } {
  if (total.unit === null) return { number: formatNumber(total.sum, locale), unit: null }
  if (!isFiat(total.unit)) return formatUnitTotal(total.unit, total.sum, locale)
  if (total.sum !== 0 && Math.abs(total.sum) < 1e-9) return { number: formatCurrency(total.sum, locale), unit: total.unit }
  const decimals = fiatDecimals(total.sum)
  // A sum too long to show exactly is scientific, never invented zeros (ADR-014 addendum)
  if (needsScientific(total.sum, decimals)) return { number: formatApproximate(total.sum, locale), unit: total.unit }
  const number = new Intl.NumberFormat(locale, { minimumFractionDigits: decimals, maximumFractionDigits: decimals }).format(
    total.sum,
  )
  return { number, unit: total.unit }
}
