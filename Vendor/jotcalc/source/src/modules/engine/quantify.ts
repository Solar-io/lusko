import { currencyCode, parseTargetUnit, refuseLowercaseRate, resolveUnit, SIGN_CODE } from './units'
import type { Target, Unit } from './units'

/**
 * The lexical pass (design §5.3): every `number unit` becomes `_q(n, "key")`,
 * which the parser evaluates to a Quantity (quantity.ts). It also reads
 * currency signs and words, `per`, a unit after `/` or `)`, and measurements
 * written side by side (`5 ft 3 in`). It runs on the expression after the
 * date pre-pass and the percent rewrites, and skips text inside `"…"`.
 */

export const UNIT_WITHOUT_NUMBER_ERROR = 'Unit without a number'
export const UNKNOWN_UNIT_ERROR = 'Unknown unit'
export const UNITS_SIDE_BY_SIDE_ERROR = 'Units side by side'
export const CONVERSION_POSITION_ERROR = 'Conversion must end the line'
/** `1 kg in g in mg`: a line converts once */
export const CONVERSION_TWICE_ERROR = 'Conversion of a conversion'
/** The prefix a variable named like a function (`min = 3`) is read through */
export const FUNCTION_NAME_PREFIX = '__name_'

export type QuantifyOptions = {
  /** Names the sheet assigns: they win over a unit or currency word in a bare position */
  assigned: ReadonlySet<string>
  /** True for a name the parser calls (`max`, `sqrt`, `date`) */
  isFunction: (name: string) => boolean
}

export type Quantified = {
  expr: string
  /** Keys of the units and currencies the line's literals name, in order (§5.4.2) */
  unitKeys: Set<string>
  /** The names the expression reads as variables */
  names: Set<string>
  /**
   * Variables named like a parser function (`min = 3`, then `min + 2`), as
   * the name the expression reads them through: expr-eval resolves a bare
   * `min` to the function before any variable
   */
  renamed: Map<string, string>
}

/** Words that are never a unit after a number */
const OPERATOR_WORDS: ReadonlySet<string> = new Set(['to', 'in', 'as', 'of', 'off', 'on', 'at', 'per', 'and', 'or'])
const CONSTANTS: ReadonlySet<string> = new Set(['E', 'PI', 'true', 'false'])
const LINE_REF_RE = /^line\d+$/
const NUMBER_RE = /^(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?/
const IDENTIFIER_RE = /^[A-Za-z_][A-Za-z0-9_]*/
const SIGNS = '$€£¥'
/** Single SI letters that are scales when glued (`10M`) and nothing when spaced (`10 M`) */
const SI_LETTER_RE = /^[kMG]$/

type UnitMatch = { key: string; unit: Unit | null; length: number }

const TWO_WORDS_RE = /^([A-Za-z][A-Za-z.]*)\s+([A-Za-z]+)(?![\w°µ²³])/
const COMPOUND_RE = /^([A-Za-zµ°][A-Za-z0-9°µ²³]*)(\s*)\/(\s*)([A-Za-z0-9°µ²³]+)/
const WORD_RE = /^(?:fl\.oz|[A-Za-zµ°][A-Za-z0-9°µ²³]*)/

/**
 * The longest unit or currency spelling at `pos` (§7.5): two words (`fl oz`,
 * `sq ft`), a compound (`km/h`, `L/100km`, also as the editor spaces it,
 * `km / h`), or one word. Throws for an ambiguous spelling.
 */
function matchUnitAt(text: string, pos: number, assigned: ReadonlySet<string>): UnitMatch | null {
  const rest = text.slice(pos)
  const two = rest.match(TWO_WORDS_RE)
  if (two) {
    const unit = resolveUnit(`${two[1]} ${two[2]}`)
    if (unit) return { key: unit.key, unit, length: two[0].length }
  }
  const compound = rest.match(COMPOUND_RE)
  if (compound && !(compound[2] + compound[3] !== '' && assigned.has(compound[4]))) {
    const unit = resolveUnit(`${compound[1]}/${compound[4]}`)
    if (unit) return { key: unit.key, unit, length: compound[0].length }
  }
  const word = rest.match(WORD_RE)
  if (!word) return null
  const unit = resolveUnit(word[0])
  if (unit) return { key: unit.key, unit, length: word[0].length }
  const code = /^[A-Za-z]+$/.test(word[0]) ? currencyCode(word[0]) : null
  return code ? { key: code, unit: null, length: word[0].length } : null
}

function skipSpaces(text: string, from: number): number {
  let at = from
  while (at < text.length && /\s/.test(text[at])) at += 1
  return at
}

/** The unit or currency a match names, for the side-by-side message */
function kindOfMatch(match: UnitMatch): string {
  return match.unit ? match.unit.kind : 'money'
}

/**
 * Rewrite `expr` so the parser sees measurements as `_q(n, "key")` calls,
 * money as `_q(n, "USD")` or `_cur("USD", x)`, and `per` as `/`. Throws the
 * lexing errors: an unknown, ambiguous or bare unit, and units side by side.
 */
export function quantify(expr: string, options: QuantifyOptions): Quantified {
  const { assigned, isFunction } = options
  const unitKeys = new Set<string>()
  const names = new Set<string>()
  const renamed = new Map<string, string>()
  /** What each open bracket closes with: `)`, or `))` for `$(…)` */
  const closers: string[] = []
  let out = ''
  let i = 0
  /** The last thing read, ignoring spaces: a `/`, a `)`, or anything else */
  let last: 'slash' | 'close' | 'other' = 'other'

  const literal = (amount: string, key: string) => {
    unitKeys.add(key)
    return `_q(${amount}, "${key}")`
  }

  /**
   * `$4/kg`, `25 USD/h`, `$25 per hour`: a literal followed by `/` or `per`
   * and a unit is one rate or price, bracketed so `2.5 kg × $4/kg` reads as
   * kg × (USD per kg). `start` is where the literal begins in `out`.
   */
  const perGroup = (start: number, pos: number, size?: { text: string; at: number }): number => {
    const p = skipSpaces(expr, pos)
    let q: number
    if (expr[p] === '/') q = skipSpaces(expr, p + 1)
    else if (/^per(?![\w])/i.test(expr.slice(p))) q = skipSpaces(expr, p + 3)
    else return pos
    const word = expr.slice(q).match(IDENTIFIER_RE)?.[0]
    if (!word && !/[µ°]/.test(expr[q] ?? '')) return pos
    if (word && expr[p] === '/' && (assigned.has(word) || expr[skipSpaces(expr, q + word.length)] === '(')) return pos
    const match = matchUnitAt(expr, q, assigned)
    if (!match) return pos
    // `5 pb/s`, `5 mb per s`: a lowercase size per a time is refused
    if (size !== undefined && match.unit) {
      const spelling = expr.slice(size.at, q + match.length).replace(/\s*\/\s*/g, '/').replace(/\s+/g, ' ')
      refuseLowercaseRate(size.text, match.unit, spelling)
    }
    out = `${out.slice(0, start)}(${out.slice(start)} / ${literal('1', match.key)})`
    return q + match.length
  }

  const readNumber = (at: number) => {
    const start = out.length
    const num = expr.slice(at).match(NUMBER_RE)?.[0] ?? ''
    let after = at + num.length
    const k = skipSpaces(expr, after)
    // `5$`, `50 €`: a sign after a number that does not start another operand
    if (SIGNS.includes(expr[k] ?? '\0')) {
      const next = expr[skipSpaces(expr, k + 1)] ?? ''
      if (!/[\d(A-Za-z_.]/.test(next)) {
        out += literal(num, SIGN_CODE[expr[k]])
        return perGroup(start, k + 1)
      }
    }
    if (k < expr.length && /[A-Za-zµ°]/.test(expr[k])) {
      const first = matchUnitAt(expr, k, assigned)
      if (first) {
        // `5 ft 3 in`, `1 h 30 min`: measurements of one kind side by side are a sum
        const run: Array<{ num: string; match: UnitMatch }> = [{ num, match: first }]
        after = k + first.length
        // Where the last unit of the run was written, for `perGroup`
        let unitAt = k
        for (;;) {
          const p = skipSpaces(expr, after)
          const next = expr.slice(p).match(NUMBER_RE)?.[0]
          if (!next || p === after) break
          const r = skipSpaces(expr, p + next.length)
          const match = /[A-Za-zµ°]/.test(expr[r] ?? '') ? matchUnitAt(expr, r, assigned) : null
          if (!match) break
          run.push({ num: next, match })
          unitAt = r
          after = r + match.length
        }
        if (run.length > 1) {
          const odd = run.find((item) => kindOfMatch(item.match) !== kindOfMatch(first) || kindOfMatch(item.match) === 'money')
          if (odd || kindOfMatch(first) === 'money') {
            const other = odd && odd !== run[0] ? odd : run[1]
            throw new Error(`${UNITS_SIDE_BY_SIDE_ERROR}: ${first.unit?.symbol ?? first.key} ${other.match.unit?.symbol ?? other.match.key}`)
          }
          out += `(${run.map((item) => literal(item.num, item.match.key)).join(' + ')})`
        } else {
          out += literal(num, first.key)
        }
        return perGroup(start, after, { text: expr.slice(unitAt, after), at: unitAt })
      }
      // An unknown word after a number (§5.3 rule 8)
      const word = expr.slice(k).match(IDENTIFIER_RE)?.[0]
      if (
        word &&
        !OPERATOR_WORDS.has(word.toLowerCase()) &&
        !assigned.has(word) &&
        !isFunction(word) &&
        !CONSTANTS.has(word) &&
        !LINE_REF_RE.test(word) &&
        (word.length >= 2 || SI_LETTER_RE.test(word))
      ) {
        throw new Error(`${UNKNOWN_UNIT_ERROR} ${word}`)
      }
    }
    out += num
    return after
  }

  while (i < expr.length) {
    const ch = expr[i]
    if (ch === '"') {
      const close = expr.indexOf('"', i + 1)
      const end = close === -1 ? expr.length : close + 1
      out += expr.slice(i, end)
      i = end
      last = 'other'
      continue
    }
    if (/\s/.test(ch)) {
      out += ch
      i += 1
      continue
    }
    if (ch === '(') {
      closers.push(')')
      out += ch
      i += 1
      last = 'other'
      continue
    }
    if (ch === ')') {
      out += closers.pop() ?? ')'
      i += 1
      last = 'close'
      // `(10 / 3) m`: a unit after a bracket multiplies it
      const j = skipSpaces(expr, i)
      const word = expr.slice(j).match(IDENTIFIER_RE)?.[0] ?? (/[µ°]/.test(expr[j] ?? '') ? expr[j] : undefined)
      if (word && !assigned.has(word) && !OPERATOR_WORDS.has(word.toLowerCase()) && expr[skipSpaces(expr, j + word.length)] !== '(') {
        const match = matchUnitAt(expr, j, assigned)
        if (match) {
          out += ` * ${literal('1', match.key)}`
          i = j + match.length
          last = 'other'
        }
      }
      continue
    }
    if (SIGNS.includes(ch)) {
      const code = SIGN_CODE[ch]
      let j = skipSpaces(expr, i + 1)
      let sign = ''
      if (expr[j] === '-') {
        sign = '-'
        j = skipSpaces(expr, j + 1)
      }
      const num = expr.slice(j).match(NUMBER_RE)?.[0]
      if (num) {
        const start = out.length
        out += literal(`${sign}${num}`, code)
        i = perGroup(start, j + num.length)
        last = 'other'
        continue
      }
      if (expr[j] === '(') {
        unitKeys.add(code)
        out += `_cur("${code}", ${sign}(`
        closers.push('))')
        i = j + 1
        last = 'other'
        continue
      }
      const name = expr.slice(j).match(IDENTIFIER_RE)?.[0]
      if (name) {
        unitKeys.add(code)
        const open = skipSpaces(expr, j + name.length)
        if (expr[open] === '(') {
          // `$max(1, 2)`: a name that is called takes its brackets along
          out += `_cur("${code}", ${sign}${name}(`
          closers.push('))')
          i = open + 1
        } else {
          names.add(name)
          out += `_cur("${code}", ${sign}${name})`
          i = j + name.length
        }
        last = 'other'
        continue
      }
      out += ch
      i += 1
      last = 'other'
      continue
    }
    if (/[\d.]/.test(ch) && NUMBER_RE.test(expr.slice(i))) {
      i = readNumber(i)
      last = 'other'
      continue
    }
    const word = expr.slice(i).match(IDENTIFIER_RE)?.[0] ?? (/[µ°]/.test(ch) ? ch : undefined)
    if (word) {
      i = readWord(i, word)
      continue
    }
    out += ch
    last = ch === '/' ? 'slash' : 'other'
    i += 1
  }
  return { expr: out, unitKeys, names, renamed }

  function readWord(at: number, word: string): number {
    const end = at + word.length
    const afterSlash = last === 'slash'
    last = 'other'
    if (expr[skipSpaces(expr, end)] === '(') {
      out += word
      return end
    }
    if (assigned.has(word)) {
      names.add(word)
      if (isFunction(word)) {
        // `min = 3` / `min + 2`: read the variable, not the function
        const alias = `${FUNCTION_NAME_PREFIX}${word}`
        renamed.set(word, alias)
        out += alias
        return end
      }
      out += word
      return end
    }
    if (word.toLowerCase() === 'per') {
      // `$25 per hour`: per followed by a unit is `/` that unit
      const p = skipSpaces(expr, end)
      const match = matchUnitAt(expr, p, assigned)
      if (!match) throw new Error(`${UNKNOWN_UNIT_ERROR} per`)
      out += `/ ${literal('1', match.key)}`
      return p + match.length
    }
    if (afterSlash) {
      // `$25/h`, `100 km / h`: a unit after `/` is "per one"
      const match = matchUnitAt(expr, at, assigned)
      if (match) {
        out += literal('1', match.key)
        return at + match.length
      }
    }
    const code = /^[A-Za-z]+$/.test(word) ? currencyCode(word) : null
    if (code !== null) {
      // A bare coin or currency word is one of it (`2 * BTC`)
      out += literal('1', code)
      return end
    }
    if (LINE_REF_RE.test(word)) names.add(word)
    if (OPERATOR_WORDS.has(word.toLowerCase()) || CONSTANTS.has(word) || LINE_REF_RE.test(word) || word.startsWith('_')) {
      out += word
      return end
    }
    // A one-letter word is left to the parser (a name being typed, `s`, `c`)
    const match = word.length >= 2 ? matchUnitAt(expr, at, assigned) : null
    if (match && match.length >= 2 && match.unit) {
      throw new Error(`${UNIT_WITHOUT_NUMBER_ERROR}: ${expr.slice(at, at + match.length)}`)
    }
    names.add(word)
    out += word
    return end
  }
}

/**
 * `X to U`, `X in U`, `X as U` (§5.3): the last top-level `to`, `in` or `as`
 * whose remainder is a target splits the line, and the whole of X converts.
 * A `to` or `as` anywhere else is refused; a non-final `in` is inches.
 *
 * A target is always a unit when it reads as one, even when the sheet has a
 * variable of that name: `m = $50` does not make `100 km in m` dollars.
 */
export function splitTarget(expr: string): { expr: string; target: Target | null; targetKey: string | null } {
  let split: { start: number; end: number } | null = null
  let depth = 0
  for (let i = 0; i < expr.length; i += 1) {
    const ch = expr[i]
    if (ch === '"') {
      const close = expr.indexOf('"', i + 1)
      if (close === -1) break
      i = close
      continue
    }
    if (ch === '(') depth += 1
    else if (ch === ')') depth -= 1
    else if (depth === 0 && /\s/.test(ch)) {
      const word = expr.slice(i).match(/^\s(to|in|as)\s/i)
      if (word) split = { start: i, end: i + word[0].length }
    }
  }
  let body = expr
  let target: Target | null = null
  if (split) {
    const remainder = expr.slice(split.end)
    target = parseTargetUnit(remainder)
    if (target) body = expr.slice(0, split.start)
    // `1kw to w`, `1 BTC to sats`: one word that is no unit is an unknown unit,
    // not a misplaced conversion
    else if (/^\s*[A-Za-z][A-Za-z0-9]*\s*$/.test(remainder)) {
      throw new Error(`${UNKNOWN_UNIT_ERROR} ${remainder.trim()}`)
    }
  }
  const plain = body.replace(/"[^"]*"/g, '""')
  // `1 kg in g in mg`: the body still ends in a conversion
  if (target && /\s(?:to|in|as)\s+\S+\s*$/i.test(plain) && targetAtEnd(plain)) {
    throw new Error(CONVERSION_TWICE_ERROR)
  }
  if (/(?<![\w$])(?:to|as)(?![\w$])/i.test(plain)) {
    throw new Error(CONVERSION_POSITION_ERROR)
  }
  // `5 km in m + 10%`: an `in` followed by a unit is a conversion, so it must end the line
  for (const match of plain.matchAll(/\sin\s+([^\s+\-*/^%()]+)/gi)) {
    if (safeTarget(match[1]) !== null && plain.slice((match.index ?? 0) + match[0].length).trim() !== '') {
      throw new Error(CONVERSION_POSITION_ERROR)
    }
  }
  return { expr: body, target, targetKey: target === null ? null : targetKeyOf(target) }
}

/** parseTargetUnit, with an ambiguous spelling read as a target too */
function safeTarget(text: string): Target | null | 'ambiguous' {
  try {
    return parseTargetUnit(text)
  } catch {
    return 'ambiguous'
  }
}

/** True when `text` ends in ` to|in|as <a target>` */
function targetAtEnd(text: string): boolean {
  const match = text.match(/\s(?:to|in|as)\s+(\S+)\s*$/i)
  if (!match) return false
  // `12 in in cm` leaves `12 in`: an inch, not a conversion
  return safeTarget(match[1]) !== null
}

function targetKeyOf(target: Target): string {
  if (target.type === 'currency') return target.code
  if (target.type === 'unit') return target.unit.key
  return target.currency ? `${target.currency}/${target.denom.key}` : `/${target.denom.key}`
}
