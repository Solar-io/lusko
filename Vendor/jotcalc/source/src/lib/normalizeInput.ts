import { caretPosition } from './sheetText'
import { functionArity } from '../modules/engine/evaluate'

/**
 * On-type auto-expand: operator spacing, Unicode display operators and inline
 * thousands separators, applied to the whole sheet text on every edit.
 * `src/lib/editPipeline.ts` is the only caller on the typing path.
 */

const MONTH =
  '(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|June?|July?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\\.?'
const ORDINAL = '(?:st|nd|rd|th)?'
/**
 * A date written with a month name: `Oct 12 2026`, `October 12th, 2026`,
 * `12 Oct 2026`, `Oct 2026`. Its year is four digits in a row, which the
 * thousands pass would otherwise turn into `2,026`.
 */
const MONTH_NAME_DATE = [
  `\\b${MONTH}\\s+\\d{1,2}${ORDINAL},?\\s+\\d{4}\\b`,
  `\\b\\d{1,2}${ORDINAL}\\s+${MONTH},?\\s+\\d{4}\\b`,
  `\\b${MONTH},?\\s+\\d{4}\\b`,
].join('|')

/**
 * Spans the auto-expand pipeline must not touch:
 * - double-quoted strings (engine args like date("2026-12-01"))
 * - US M/D/YYYY and ISO date literals (the date pre-pass needs ASCII digits
 *   and separators; spacing/÷/thousands around them would break the match)
 * - dates written with a month name (their year is not a number to group)
 * - URLs
 *
 * Protected spans are shielded behind a NUL sentinel (a char that cannot be
 * typed into the textarea) and restored after the transform. `held` shields
 * one more span, `[start, end)`: the date or exponent being edited at the
 * caret (`heldRunAt`).
 */
/** A month number 1-12 and a day number 1-31, padded or not */
const MONTH_NUMBER = '(?:0?[1-9]|1[0-2])'
const DAY_NUMBER = '(?:0?[1-9]|[12]\\d|3[01])'

const PROTECTED_SPAN_RE = new RegExp(
  [
    // A string, closed or still being typed (`date("2026-01-` with no closing
    // quote yet): nothing inside double quotes is ever spaced or grouped
    '"[^"]*(?:"|$)',
    '\\b\\d{1,2}\\/\\d{1,2}\\/\\d{4}\\b',
    // A date-shaped run with a short year (`12/25/26`, `12/25/202`) or a
    // three-digit ISO year (`202-12-25`), month 1-12 and day 1-31: kept whole
    // after the caret leaves it, so the engine refuses it as a short-year date
    // (ADR-20260930-028) instead of reading a spaced division or subtraction.
    // A one-digit third part (`10/2/2`) and spaced text stay arithmetic.
    `\\b${MONTH_NUMBER}\\/${DAY_NUMBER}\\/\\d{2,3}\\b`,
    `\\b\\d{3}-${MONTH_NUMBER}-${DAY_NUMBER}\\b`,
    // ISO-shaped, padded or not (`2026-12-25`, `2026-1-5`), typed with no
    // spaces. The engine reads this shape as a date and refuses one that is
    // not a day (`2026-13-5`), so the editor keeps it whole too.
    '\\b\\d{4}-\\d{1,2}-\\d{1,2}\\b',
    MONTH_NAME_DATE,
    '[a-zA-Z][a-zA-Z0-9+.-]*:\\/\\/\\S+',
  ].join('|'),
  'gi',
)

const SENTINEL = String.fromCharCode(0)

function protectSpans(
  text: string,
  held?: readonly [number, number] | null,
): { shielded: string; restore: (t: string) => string } {
  const spans: string[] = []
  let source = text
  // The held span first, so the main pass cannot match part of it
  if (held) {
    spans.push(text.slice(held[0], held[1]))
    source = `${text.slice(0, held[0])}${SENTINEL}0${SENTINEL}${text.slice(held[1])}`
  }
  const shielded = source.replace(PROTECTED_SPAN_RE, (match) => {
    spans.push(match)
    return `${SENTINEL}${spans.length - 1}${SENTINEL}`
  })
  const sentinelPattern = new RegExp(`${SENTINEL}(\\d+)${SENTINEL}`, 'g')
  return {
    shielded,
    restore: (t) => t.replace(sentinelPattern, (_, i) => spans[Number(i)] ?? ''),
  }
}

/**
 * Old spacing pass, then the handoff's Unicode display forms. The spacing
 * classes include the Unicode glyphs themselves: without them, `4 ×5` (typed
 * as `4*5`, converted one keystroke earlier) would never gain the trailing
 * space, because the `*` had already become `×` by the time `5` arrived.
 */
const OPERATOR_CLASS = '+\\-*/=×÷−'

/**
 * Stand-ins (characters that cannot be typed into the textarea) for text the
 * spacing pass must leave whole: the sign of a number's exponent (`1e-7`,
 * `2.5E+3`), which is not an operator, and the comparisons `==`, `!=`, `<=`,
 * `>=`, which are one operator, not `=` beside another sign.
 */
const KEEP: Record<string, string> = {
  '+': '\uE001',
  '-': '\uE002',
  '==': '\uE003',
  '!=': '\uE004',
  '<=': '\uE005',
  '>=': '\uE006',
}
const KEPT = new Map(Object.entries(KEEP).map(([text, mark]) => [mark, text]))
/** `1e-7`, `1.5e-5`, `.5E+3`: the sign after a number's `e` */
const EXPONENT_SIGN_RE = /(?<![\w.])((?:\d+(?:\.\d*)?|\.\d+)[eE])([+-])(?=\d|$)/g
const COMPARISON_RE = /==|!=|<=|>=/g

function expandOperators(text: string): string {
  // A comparison (kept as one mark) is spaced like any operator: `1000==1000` → `1,000 == 1,000`
  const after = new RegExp(`([${OPERATOR_CLASS}\uE003-\uE006])(\\S)`, 'g')
  const before = new RegExp(`(\\S)([${OPERATOR_CLASS}\uE003-\uE006])`, 'g')
  return text
    .replace(EXPONENT_SIGN_RE, (_, mantissa: string, sign: string) => `${mantissa}${KEEP[sign]}`)
    .replace(COMPARISON_RE, (operator) => KEEP[operator])
    .replace(after, '$1 $2')
    .replace(before, '$1 $2')
    .replace(/\*/g, '×')
    .replace(/\//g, '÷')
    .replace(/-/g, '−')
}

/** The exponent signs and comparisons expandOperators set aside */
function restoreKept(text: string): string {
  return text.replace(/[\uE001-\uE006]/g, (mark) => KEPT.get(mark) ?? mark)
}

/**
 * Offsets inside the brackets of a call to a function the engine knows
 * (`max(`, `sqrt(`), up to its `)` or the end of the line. Digits there are
 * not grouped: a comma inside a call can separate arguments, so a grouping
 * comma would make `max(1000,2000)` ambiguous (ADR-20260930-011).
 */
export function insideCalls(text: string): (offset: number) => boolean {
  const ranges: Array<[number, number]> = []
  const stack: Array<number | null> = []
  for (let i = 0; i < text.length; i += 1) {
    if (text[i] === '(') {
      const name = text.slice(0, i).match(/(?<![\w$.])([A-Za-z_]\w*)\s*$/)
      stack.push(name && functionArity(name[1]) ? i : null)
    } else if (text[i] === ')') {
      const open = stack.pop()
      if (open != null) ranges.push([open, i])
    }
  }
  for (const open of stack) if (open != null) ranges.push([open, text.length])
  return (offset) => ranges.some(([open, close]) => offset > open && offset < close)
}

/**
 * Offsets of `line` inside double quotes: after an opening `"`, up to and
 * including its closing `"` or the end of the line, as `PROTECTED_SPAN_RE`
 * reads a string. Text there is left exactly as typed by every edit path:
 * a comma is never taken for a grouping comma, so typing a `.`, Backspace,
 * Delete or a cut inside `"2,150.00 USD"` never regroups it (QA round 2).
 */
export function insideQuotes(line: string): (offset: number) => boolean {
  const ranges: Array<[number, number]> = []
  for (const string of line.matchAll(/"[^"\n]*(?:"|$)/gm)) {
    const open = string.index ?? 0
    const closed = string[0].length > 1 && string[0].endsWith('"')
    ranges.push([open, closed ? open + string[0].length - 1 : open + string[0].length])
  }
  return (offset) => ranges.some(([open, close]) => offset > open && offset <= close)
}

/**
 * A run of digits and commas, not after a word character, a decimal point,
 * a comma, a protected-span sentinel or an exponent sign
 */
const DIGIT_RUN_RE = new RegExp(`(?<![\\w.,${SENTINEL}])\\d+(?:,\\d+)*`, 'g')

/** `1234567` → `1,234,567`, exactly (no rounding through a float) */
function groupDigits(digits: string): string {
  return digits.replace(/^0+(?=\d)/, '').replace(/\B(?=(\d{3})+(?!\d))/g, ',')
}

/**
 * Inline thousands separators, outside function calls. A run of digits is
 * grouped; the fraction of a decimal (`3.14159`), an exponent (`1e-3000`)
 * and digits glued to a word (`line1000`) are not.
 *
 * A run the editor grouped earlier and the user has since typed into
 * (`1,000` then `0` → `1,0000`) is regrouped (`10,000`): a group of more
 * than three digits after a comma is never a thousands separator someone
 * wrote. A run with a shorter group (`1,5`) is left as typed.
 */
function formatNumbersInline(text: string): string {
  const inCall = insideCalls(text)
  return text.replace(DIGIT_RUN_RE, (run: string, offset: number) => {
    if (inCall(offset)) return run
    const groups = run.split(',')
    const later = groups.slice(1)
    if (later.length > 0 && (later.every((group) => group.length === 3) || later.some((group) => group.length < 3))) {
      return run
    }
    const digits = groups.join('')
    return digits.length < 4 ? run : groupDigits(digits)
  })
}

/**
 * An ISO date being typed at the caret (`2026-`, `2026-12-2`): its year was
 * grouped to `2,026` before the `-` arrived, so it is ungrouped here and left
 * alone until the date is complete or the cluster ends.
 */
const PARTIAL_ISO_RE = /(?:^|(?<=[\s(]))(\d),?(\d{3})(-\d{0,2}(?:-\d{0,2})?)$/

export type NormalizeOptions = {
  /**
   * The edit took text away (Backspace, Delete, cut, typing over a
   * selection): a grouped number at the caret is regrouped from its digits.
   */
  removed?: boolean
  /**
   * Set by `normalizeEdit` on its caret pass (the text up to the caret): the
   * full line holds a date or exponent at the caret (`heldRunAt`), so the
   * digits that end this text are part of it and are left as typed.
   */
  heldTail?: boolean
}

/**
 * The line with the grouped number the caret is in or beside written as bare
 * digits (`10,00` → `1000`), so the grouping pass groups it afresh
 * (`1,000`). Only after an edit that removed text: a run left with a short
 * group (`1,23` after Backspace on `1,234`) or an empty one (`1,,567` after
 * cutting `234` from `1,234,567`) was the editor's own grouping, not a comma
 * someone typed. A comma a deletion left at either end (`,234`, `1,234,`)
 * goes too. A run that ends in a `.` just before the caret counts as beside
 * it: that is a point typed into a grouped number (`insertText`).
 *
 * Numbers inside a function call keep their commas (ADR-20260930-011), and
 * so does the fraction of a decimal. A number inside double quotes is never
 * beside a caret that reaches here: `normalizeLine` skips a caret inside
 * quotes, and a quoted run ends at its closing quote.
 */
function ungroupRunAt(line: string, col: number): string {
  const inCall = insideCalls(line)
  for (const run of line.matchAll(/(?<![\w.,])[\d,]*\d[\d,]*/g)) {
    if (!run[0].includes(',')) continue
    const start = run.index ?? 0
    const end = start + run[0].length
    const beside = col >= start && (col <= end || (col === end + 1 && line[end] === '.'))
    if (!beside || inCall(start)) continue
    return `${line.slice(0, start)}${run[0].replace(/,/g, '')}${line.slice(end)}`
  }
  return line
}

/** `12/25/2026` being typed or edited: month, day, year so far */
const SLASH_DATE_PART_RE = /^\d{1,2}\/\d{0,2}(?:\/\d{0,4})?$/
/**
 * `2026-12-25` being typed: a whole year, then month and day so far. A
 * three-digit year too (`202-12-25`), so the engine sees it whole and refuses
 * it as a short-year date rather than a spaced subtraction.
 */
const ISO_DATE_PART_RE = /^\d{3,4}-\d{0,2}(?:-\d{0,2})?$/
/** `202-12-25`: an ISO date whose year is being edited (the caret is inside it) */
const ISO_DATE_EDIT_RE = /^\d{1,4}-\d{1,2}-\d{1,2}$/
/** `-12-25` with the caret before it: an ISO date whose whole year was just deleted */
const ISO_DATE_NO_YEAR_RE = /^-\d{1,2}-\d{1,2}$/
/** `1e-`, `2.5E+`: a number whose exponent sign was just typed or left bare by Backspace */
const BARE_EXPONENT_RE = /(?<![\w.])(?:\d+(?:\.\d*)?|\.\d+)[eE][+-]$/

/**
 * The span of `line` the caret is editing that the transforms must leave as
 * typed for now, `[start, end)`, or null:
 *
 * - a date-shaped run of digits and `/` or `-` (`12/25/202` after Backspace
 *   on the year, `12/2|5/2026`, `2026-12-`, `202-12-25`). Its `/` is a date
 *   separator, never `÷`, while it is being edited; once the caret leaves it
 *   is a full date literal (protected) or plain division.
 * - a number with a bare exponent sign before the caret (`1e-` in `1e- + 2`
 *   after Backspace on the 7 of `1e-7`): the sign is not a minus.
 *
 * The run starts a line or follows a space or `(`, as a date literal does.
 * `tail`: the line ends at the caret (`normalizeEdit`'s caret pass) and the
 * full line holds such a span there, so the run ending here is held whatever
 * its shape (`2026` of `2026|-12-25`).
 */
export function heldRunAt(line: string, col: number, tail = false): [number, number] | null {
  const exponent = line.slice(0, col).match(BARE_EXPONENT_RE)
  if (exponent) return [col - exponent[0].length, col]
  let start = col
  while (start > 0 && /[\d/-]/.test(line[start - 1])) start -= 1
  let end = col
  while (end < line.length && /[\d/-]/.test(line[end])) end += 1
  if (start === end || (start > 0 && !/[\s(]/.test(line[start - 1]))) return null
  if (tail) return /\d/.test(line.slice(start, end)) ? [start, end] : null
  const before = line.slice(start, col)
  const run = line.slice(start, end)
  const held =
    (SLASH_DATE_PART_RE.test(before) && SLASH_DATE_PART_RE.test(run)) ||
    (ISO_DATE_PART_RE.test(before) && ISO_DATE_PART_RE.test(run)) ||
    (col < end && ISO_DATE_EDIT_RE.test(run)) ||
    (col === start && ISO_DATE_NO_YEAR_RE.test(run))
  return held ? [start, end] : null
}

/** A line holding nothing but one `/`: possibly the first half of a `//` note. */
const LONE_SLASH_RE = /^\s*\/\s*$/
/** A single `/` (not `//`) at the start of a line, with its indent. */
const LEADING_SLASH_RE = /^\s*\/(?!\/)/
/**
 * What the line looks like when a second `/` follows the first on a line below
 * a result: the first was rewritten to `lineN ÷ ` by operator-prepend
 * (editPipeline `operatorPrepend`) before the second arrived.
 */
const PREPENDED_SLASH_RE = /^(\s*)line\d+ ÷ \/$/

/** One line through the pipeline; `col` is the caret's column when it is on this line. */
function normalizeLine(original: string, col: number | null, options: NormalizeOptions): { line: string; held: boolean } {
  let line = original
  const trimmed = line.trimStart()
  if (trimmed.startsWith('#') || trimmed.startsWith('//')) return { line, held: false }
  if (LONE_SLASH_RE.test(line)) return { line, held: false }
  let held: [number, number] | null = null
  // A caret inside double quotes: the string is protected whole, so nothing
  // at the caret is ungrouped, held or rewritten
  if (col !== null && !insideQuotes(line)(col)) {
    // `/` just typed at the start of a line that already has text (`/b = 20`):
    // it may be the first half of `//`, so it waits for the next key too.
    const leadingSlash = line.match(LEADING_SLASH_RE)
    if (leadingSlash && col === leadingSlash[0].length) return { line, held: false }
    const prepended = col === line.length ? line.match(PREPENDED_SLASH_RE) : null
    if (prepended) return { line: `${prepended[1]}//`, held: false }
    let at = col
    if (options.removed) {
      const ungrouped = ungroupRunAt(line, at)
      // Commas before the caret went with the grouping
      at -= line.slice(0, at).length - ungroupRunAt(line.slice(0, at), at).length
      line = ungrouped
    }
    const before = line.slice(0, at)
    const iso = before.match(PARTIAL_ISO_RE)
    if (iso) {
      const kept = `${iso[1]}${iso[2]}${iso[3]}`
      line = `${before.slice(0, before.length - iso[0].length)}${kept}${line.slice(at)}`
      at -= iso[0].length - kept.length
    }
    held = heldRunAt(line, at, options.heldTail === true && at === line.length)
  }
  const { shielded, restore } = protectSpans(line, held)
  return { line: restore(restoreKept(formatNumbersInline(expandOperators(shielded)))), held: held !== null }
}

/**
 * Full on-type pipeline. Heading (`#`) and comment (`//`) lines pass through.
 *
 * `caret` (the offset being typed at) defers slash/number transforms on a
 * date or exponent being edited at the caret (`heldRunAt`): `12/1/2`
 * mid-typing may still grow into `12/1/2026`, and spacing/÷ applied to the
 * partial form is unrecoverable. The run is transformed on the first
 * keystroke that ends it (space, operator, newline): then it is either a
 * complete date literal (protected) or a plain division (`6/2 ` → `6 ÷ 2 `).
 *
 * A `//` note has to survive being typed one key at a time. So a lone `/` at
 * the start of a line is left as it is until the next key says what it was:
 * another `/` makes the line a note, anything else makes it a division.
 */
export function normalizeInput(text: string, caret?: number, options: NormalizeOptions = {}): string {
  return transform(text, caret, options).content
}

function transform(text: string, caret: number | undefined, options: NormalizeOptions): { content: string; held: boolean } {
  const pos = caret == null ? null : caretPosition(text, caret)
  let held = false
  const content = text
    .split('\n')
    .map((line, i) => {
      const result = normalizeLine(line, pos && pos.line === i ? pos.col : null, options)
      if (pos && pos.line === i) held = result.held
      return result.line
    })
    .join('\n')
  return { content, held }
}

/**
 * `normalizeInput` with the caret carried through: the caret lands where the
 * text before it ends once that text has been through the same transforms.
 * When the caret line holds a date or exponent being edited, the caret pass
 * holds the digits that end it as well (`2026|-12-25` must not count the
 * year as `2,026`).
 */
export function normalizeEdit(text: string, caret: number, options: NormalizeOptions = {}): { content: string; caret: number } {
  const { content, held } = transform(text, caret, options)
  if (content === text) return { content, caret }
  const prefix = transform(text.slice(0, caret), caret, { ...options, heldTail: held }).content
  if (content.startsWith(prefix)) return { content, caret: prefix.length }
  // The text before the caret groups differently on its own than inside the
  // whole number (`12,345|,678` less the 6 is `1,234,5|78`, but `12345`
  // alone is `12,345`): land after as many characters, not counting commas
  // and spaces, as the transformed prefix holds.
  return { content, caret: alignCaret(content, prefix) }
}

/** The offset in `content` just after the characters of `prefix`, commas and spaces aside. */
function alignCaret(content: string, prefix: string): number {
  const significant = (char: string) => char !== ',' && char !== ' '
  let remaining = Array.from(prefix).filter(significant).length
  let offset = 0
  while (remaining > 0 && offset < content.length) {
    if (significant(content[offset])) remaining -= 1
    offset += 1
  }
  return offset
}
