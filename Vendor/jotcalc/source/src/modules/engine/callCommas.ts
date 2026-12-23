/**
 * Commas inside function calls (ADR-20260930-011, revised after QA).
 *
 * The editor groups digits (`4096` → `4,096`) and people type `1,000`, so a
 * comma between digits is usually a thousands separator. Inside a call it may
 * also separate arguments. This module decides, per call, which each comma is:
 *
 * - Only a known function name followed by `(` is a call. Plain brackets,
 *   `20% of (1,000 + 500)` and `$(1,000)` are not, so `1,000` is one thousand.
 * - A one-argument function (`sqrt`, `abs`, `round`, `log` …) has no argument
 *   separators: `sqrt(4,096)` is 64 and `round(1,000,000)` is a million.
 * - A multi-argument call that writes any separator as `, ` (comma, space)
 *   reads a comma directly between digits as a thousands separator:
 *   `max(10, 1,000)` is 1,000 and `max(1,000, 2,000)` is 2,000.
 * - A multi-argument call with no `, ` and a run that could be thousands
 *   (`max(100,200)`) is refused, naming both readings:
 *   `Ambiguous comma: max(100, 200) or max(100200)`. A comma that cannot be a
 *   thousands separator (`max(1.5,200)`, `max(0,500)`) separates arguments.
 *
 * Argument separators come back as `, ` so the later thousands pass, which
 * removes a comma directly between digits, never joins two arguments.
 */

/** The engine's message for an ambiguous comma; lib/errorWording.ts reads both readings from it */
export const AMBIGUOUS_COMMA_ERROR = 'Ambiguous comma'
/**
 * The message for a comma between digits that cannot be a thousands separator
 * in a call that separates its arguments with `, ` (`max(12,45, 1)`)
 */
export const MISPLACED_COMMA_ERROR = 'Misplaced comma'

/** How many arguments a name takes when called: null when it is not a function */
export type ArityOf = (name: string) => 'one' | 'many' | null

/** Digits joined by commas, not the fraction of a decimal (`1.5,200` starts no run) */
const DIGIT_RUN = /(?<![\w.])\d+(?:,\d+)*/g

/**
 * Offsets of the commas that could be thousands separators, reading each run
 * of digits and commas left to right: a lead group of 1-3 digits not starting
 * with 0, then every group of exactly 3. `1,000,2,000` is 1000 and 2000;
 * `0,500` and `1,5` have none.
 */
function thousandsCommas(text: string): number[] {
  const commas: number[] = []
  for (const run of text.matchAll(DIGIT_RUN)) {
    const groups = run[0].split(',')
    let at = run.index ?? 0
    for (let i = 0; i < groups.length; ) {
      let next = i + 1
      if (/^[1-9]\d{0,2}$/.test(groups[i])) {
        let offset = at + groups[i].length
        while (next < groups.length && groups[next].length === 3) {
          commas.push(offset)
          offset += 1 + groups[next].length
          next += 1
        }
      }
      for (let k = i; k < next; k += 1) at += groups[k].length + 1
      i = next
    }
  }
  return commas
}

type Call = { name: string; nameStart: number; open: number; close: number; arity: 'one' | 'many'; commas: number[] }

/** Every call to a known function, with its own top-level commas. `close` is the `)` or the text's end. */
export function findCalls(expr: string, arityOf: ArityOf): Call[] {
  const calls: Call[] = []
  const stack: Array<Call | null> = []
  for (let i = 0; i < expr.length; i += 1) {
    const ch = expr[i]
    if (ch === '"') {
      const close = expr.indexOf('"', i + 1)
      if (close === -1) break
      i = close
    } else if (ch === '(') {
      const name = expr.slice(0, i).match(/(?<![\w$.])([A-Za-z_][\w]*)\s*$/)
      const arity = name ? arityOf(name[1]) : null
      if (name && arity) {
        const call: Call = { name: name[1], nameStart: i - name[0].length, open: i, close: expr.length, arity, commas: [] }
        calls.push(call)
        stack.push(call)
      } else stack.push(null)
    } else if (ch === ')') {
      const call = stack.pop()
      if (call) call.close = i
    } else if (ch === ',') {
      stack[stack.length - 1]?.commas.push(i)
    }
  }
  return calls
}

/**
 * The expression with each call's argument commas written `, `, or an
 * `Ambiguous comma: <as arguments> or <as thousands>` error.
 */
export function resolveCallCommas(expr: string, arityOf: ArityOf): string {
  /** Offsets of commas to write as `, ` */
  const separators = new Set<number>()
  for (const call of findCalls(expr, arityOf)) {
    if (call.arity === 'one' || call.commas.length === 0) continue
    const between = (at: number) => /\d/.test(expr[at - 1] ?? '') && /\d/.test(expr[at + 1] ?? '')
    const spaced = call.commas.some((at) => /\s/.test(expr[at + 1] ?? ''))
    // Commas a thousands separator could be, read greedily left to right
    const thousands = new Set<number>()
    for (const at of thousandsCommas(expr.slice(0, call.close))) {
      if (at > call.open && call.commas.includes(at)) thousands.add(at)
    }
    const ambiguous = spaced
      ? call.commas.filter((at) => between(at) && !thousands.has(at))
      : call.commas.filter((at) => thousands.has(at))
    if (ambiguous.length > 0) {
      const end = call.close < expr.length ? call.close + 1 : expr.length
      const rewrite = (join: ReadonlySet<number>) => {
        let text = ''
        for (let i = call.nameStart; i < end; i += 1) {
          if (!call.commas.includes(i)) text += expr[i]
          else if (!join.has(i)) text += /\s/.test(expr[i + 1] ?? '') ? ',' : ', '
        }
        return text
      }
      const asThousands = new Set(spaced ? [...thousands, ...ambiguous] : thousands)
      const kind = spaced ? MISPLACED_COMMA_ERROR : AMBIGUOUS_COMMA_ERROR
      throw new Error(`${kind}: ${rewrite(new Set())} or ${rewrite(asThousands)}`)
    }
    for (const at of call.commas) if (!thousands.has(at) || !spaced) separators.add(at)
  }
  if (separators.size === 0) return expr
  let out = ''
  for (let i = 0; i < expr.length; i += 1) {
    out += expr[i]
    if (separators.has(i) && !/\s/.test(expr[i + 1] ?? '')) out += ' '
  }
  return out
}
