/**
 * The ⌘/Ctrl-click number scrub: which number on a line a click means, and
 * how a scrubbed value is written back. Pure; the ledger only calls these.
 */

export type NumberToken = {
  /** Offset of the first digit */
  start: number
  /** Offset just past the last digit */
  end: number
  /** The number as written, separators included (`2,150`) */
  text: string
  value: number
}

// A grouped number (`2,150`, `1,234.50`) before a plain one, so `2,150` is
// read whole rather than as `2`. The lookbehind keeps digits that belong to a
// name (`item3`, `line12`) or to a number already read out of the token.
const NUMBER_TOKEN_RE = /(?<![A-Za-z_\d.,])(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d+)?/g

/** Every number on the line, left to right. */
export function numberTokens(line: string): NumberToken[] {
  return Array.from(line.matchAll(NUMBER_TOKEN_RE), (match) => {
    const text = match[0]
    const start = match.index ?? 0
    return { start, end: start + text.length, text, value: Number(text.replace(/,/g, '')) }
  })
}

/**
 * The number a click at column `col` means: the one under it (a caret just
 * after the last digit counts), else the nearest one; null when the line has
 * no number.
 */
export function numberAt(line: string, col: number): NumberToken | null {
  let best: NumberToken | null = null
  let bestDistance = Infinity
  for (const token of numberTokens(line)) {
    const distance = col < token.start ? token.start - col : col > token.end ? col - token.end : 0
    if (distance < bestDistance) {
      best = token
      bestDistance = distance
    }
  }
  return best
}

/** `value` written the way `original` was: its separators and its number of decimals. */
function formatLike(original: string, value: number): string {
  const decimals = original.split('.')[1]?.length ?? 0
  const fixed = Math.abs(value).toFixed(decimals)
  const [whole, fraction] = fixed.split('.')
  const grouped = original.includes(',') ? whole.replace(/\B(?=(\d{3})+(?!\d))/g, ',') : whole
  return `${value < 0 ? '-' : ''}${grouped}${fraction !== undefined ? `.${fraction}` : ''}`
}

/**
 * Replace the number starting at column `start` with `value`, keeping its
 * formatting (`$2,150` scrubbed to 2151 is `$2,151`). The line is returned
 * unchanged when no number starts there.
 */
export function replaceNumberAt(line: string, start: number, value: number): string {
  const token = numberTokens(line).find((candidate) => candidate.start === start)
  if (!token) return line
  return line.slice(0, token.start) + formatLike(token.text, value) + line.slice(token.end)
}
