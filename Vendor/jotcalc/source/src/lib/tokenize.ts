/**
 * Syntax token classifier for one ledger line.
 *
 * The rendered row sits under a transparent textarea holding the same text,
 * so tokens may only ever SPLIT the line, never change it:
 * `tokenizeLine(line).map((t) => t.text).join('') === line` for every line
 * (pinned by tests/unit/syntaxTokens.spec.ts).
 */

import { isUnitWord, parseTargetUnit } from '../modules/engine/units'

export type TokenKind =
  | 'number'
  | 'variable'
  | 'operator'
  | 'unit'
  | 'line-ref'
  | 'section'
  | 'heading'
  /** The `# ` in front of a sheet title */
  | 'mark'
  | 'comment'
  | 'plain'

export type SyntaxToken = { text: string; kind: TokenKind }

const LINE_REF_RE = /^line\d+$/
// Number with an optional currency sign and SI suffix: `92k`, `$148`, `1,400`
// (never `g`: `5g` is five grams, ADR-20260930-019)
const NUMBER_RE = /^([$€£¥]?)(\d[\d_,]*(?:\.\d+)?[kKMG]?)$/
// A unit glued to its number: `5km`, `60km/h`, `100°F`, `3m`, `5gb`
const GLUED_UNIT_RE = /^([$€£¥]?)(\d[\d_,]*(?:\.\d+)?)([A-Za-z°µ][A-Za-z0-9°µ²³/]*)$/
// `200d` / `2w` / `6m` / `1y`: natural-date spans split into number + unit ink
const NUMBER_UNIT_SUFFIX_RE = /^([$€£¥]?)(\d[\d_,]*(?:\.\d+)?)([dwmy])$/
// `rate=` before auto-expand inserts the space
const FUSED_ASSIGN_RE = /^([a-zA-Z][a-zA-Z0-9_]*)=$/
const IDENTIFIER_RE = /^[a-zA-Z][a-zA-Z0-9_]*$/
// ASCII (pre-transform) and Unicode (post-transform) operator glyphs
const OPERATOR_CHAR_RE = /^[+\-*/=−×÷]$/
const PAREN_RE = /^[()]$/
const WHITESPACE_RE = /^\s+$/
// `# Title`: the mark is the hash with the whitespace around it
const TITLE_RE = /^(\s*#\s*)([\s\S]*)$/

/** Always operators; `in` depends on where it is (see `inIsKeyword`) */
const OPERATOR_WORDS = new Set(['to', 'as', 'per'])
/**
 * `20% of 100`, `20% off 50`, `vat on 250`: operators only after a percent, a
 * bracket or a name, so `on` in `Spend on food:` stays plain text
 */
const PERCENT_WORDS = new Set(['of', 'off', 'on'])
const DATE_WORDS = new Set(['today', 'now'])

/** A piece that is a number, with or without a sign or SI suffix */
const STARTS_WITH_NUMBER_RE = /^[$€£¥]?\d/

/**
 * `in` after a number is inches (`48 in`, `5 in + 3 in`) unless what follows
 * it to the end of the line is a conversion target (`12 in in cm`,
 * `5 in EUR`), as the engine reads it (design §5.3, §10).
 */
function inIsKeyword(rest: string): boolean {
  try {
    return parseTargetUnit(rest.trim()) !== null
  } catch {
    // An ambiguous target (`in mb/s`) is still a target
    return true
  }
}

/** A piece made of units and numbers around `/` (`$25/h`, `/day`, `$/week`, `USD/h`): each part inked */
function splitRate(piece: string): SyntaxToken[] | null {
  if (!piece.includes('/') || piece === '/') return null
  const parts = piece.split('/')
  const tokens: SyntaxToken[] = []
  for (const [i, part] of parts.entries()) {
    if (i > 0) tokens.push({ text: '/', kind: 'operator' })
    if (part === '') continue
    const number = part.match(NUMBER_RE)
    if (number) {
      if (number[1] !== '') tokens.push({ text: number[1], kind: 'unit' })
      tokens.push({ text: number[2], kind: 'number' })
    } else if (isUnitWord(part)) {
      tokens.push({ text: part, kind: 'unit' })
    } else {
      return null
    }
  }
  // A date (`12/1/2026`) has no unit in it and stays one plain piece
  return tokens.some((token) => token.kind === 'unit') ? tokens : null
}

/**
 * @param knownVariables names assigned anywhere in the sheet; an identifier in
 *   this set is a `variable` where it is used, not only where it is assigned.
 */
export function tokenizeLine(line: string, knownVariables?: ReadonlySet<string>): SyntaxToken[] {
  const trimmed = line.trimStart()
  if (trimmed.startsWith('##')) return [{ text: line, kind: 'section' }]
  if (trimmed.startsWith('#')) {
    const title = line.match(TITLE_RE)
    if (!title) return [{ text: line, kind: 'heading' }]
    const tokens: SyntaxToken[] = [{ text: title[1], kind: 'mark' }]
    if (title[2] !== '') tokens.push({ text: title[2], kind: 'heading' })
    return tokens
  }
  if (trimmed.startsWith('//')) return [{ text: line, kind: 'comment' }]
  if (line === '') return []

  // Whitespace runs, brackets and a comma ending a word (`min(a, b)`) are
  // pieces of their own; every character of the line lands in exactly one
  // piece. A comma inside a word (`1,400`) stays where it is.
  const pieces = line
    .split(/(\s+|[()])/)
    .flatMap((piece) => (piece.length > 1 && piece.endsWith(',') ? [piece.slice(0, -1), ','] : [piece]))
    .filter((piece) => piece !== '')
  const wordIdx: number[] = []
  pieces.forEach((piece, i) => {
    if (!WHITESPACE_RE.test(piece)) wordIdx.push(i)
  })

  // `days until` / `days since` read as one date phrase: both words unit ink
  const phraseUnit = new Set<number>()
  for (let k = 0; k + 1 < wordIdx.length; k += 1) {
    const head = pieces[wordIdx[k]].toLowerCase()
    const tail = pieces[wordIdx[k + 1]].toLowerCase()
    if (head === 'days' && (tail === 'until' || tail === 'since')) {
      phraseUnit.add(wordIdx[k])
      phraseUnit.add(wordIdx[k + 1])
    }
  }

  // Units written as two words (`fl oz`, `sq ft`, `square feet`): both words unit ink
  for (let k = 0; k + 1 < wordIdx.length; k += 1) {
    const [a, b] = [wordIdx[k], wordIdx[k + 1]]
    if (b === a + 2 && /^\s+$/.test(pieces[a + 1]) && /^[A-Za-z.]+$/.test(pieces[a]) && /^[A-Za-z]+$/.test(pieces[b])) {
      if (isUnitWord(`${pieces[a]} ${pieces[b]}`)) {
        phraseUnit.add(a)
        phraseUnit.add(b)
      }
    }
  }

  const tokens: SyntaxToken[] = []
  pieces.forEach((piece, i) => {
    if (WHITESPACE_RE.test(piece)) {
      tokens.push({ text: piece, kind: 'plain' })
      return
    }
    if (PAREN_RE.test(piece) || piece === ',') {
      tokens.push({ text: piece, kind: 'operator' })
      return
    }
    if (phraseUnit.has(i)) {
      tokens.push({ text: piece, kind: 'unit' })
      return
    }
    if (LINE_REF_RE.test(piece)) {
      tokens.push({ text: piece, kind: 'line-ref' })
      return
    }
    const numSuffix = piece.match(NUMBER_UNIT_SUFFIX_RE)
    if (numSuffix) {
      if (numSuffix[1] !== '') tokens.push({ text: numSuffix[1], kind: 'unit' })
      tokens.push({ text: numSuffix[2], kind: 'number' })
      tokens.push({ text: numSuffix[3], kind: 'unit' })
      return
    }
    const number = piece.match(NUMBER_RE)
    if (number) {
      // A leading `$`, `€`, `£` or `¥` is the unit of the number, in unit ink.
      if (number[1] !== '') tokens.push({ text: number[1], kind: 'unit' })
      tokens.push({ text: number[2], kind: 'number' })
      return
    }
    const glued = piece.match(GLUED_UNIT_RE)
    if (glued && isUnitWord(glued[3])) {
      if (glued[1] !== '') tokens.push({ text: glued[1], kind: 'unit' })
      tokens.push({ text: glued[2], kind: 'number' })
      tokens.push({ text: glued[3], kind: 'unit' })
      return
    }
    const fused = piece.match(FUSED_ASSIGN_RE)
    if (fused) {
      tokens.push({ text: fused[1], kind: 'variable' })
      tokens.push({ text: '=', kind: 'operator' })
      return
    }
    // `rate = 92k`: an identifier whose next word is `=` is being assigned
    const nextIdx = wordIdx[wordIdx.indexOf(i) + 1]
    if (IDENTIFIER_RE.test(piece) && nextIdx !== undefined && pieces[nextIdx] === '=') {
      tokens.push({ text: piece, kind: 'variable' })
      return
    }
    if (OPERATOR_CHAR_RE.test(piece)) {
      tokens.push({ text: piece, kind: 'operator' })
      return
    }
    if (OPERATOR_WORDS.has(piece.toLowerCase())) {
      tokens.push({ text: piece, kind: 'operator' })
      return
    }
    if (piece.toLowerCase() === 'in') {
      const before = wordIdx[wordIdx.indexOf(i) - 1]
      const afterNumber = before !== undefined && STARTS_WITH_NUMBER_RE.test(pieces[before])
      const rest = pieces.slice(i + 1).join('')
      tokens.push({ text: piece, kind: afterNumber && !inIsKeyword(rest) ? 'unit' : 'operator' })
      return
    }
    if (PERCENT_WORDS.has(piece.toLowerCase())) {
      const before = wordIdx[wordIdx.indexOf(i) - 1]
      const previous = before === undefined ? '' : pieces[before]
      if (previous.endsWith('%') || previous === ')' || knownVariables?.has(previous) || LINE_REF_RE.test(previous)) {
        tokens.push({ text: piece, kind: 'operator' })
        return
      }
    }
    if (knownVariables?.has(piece)) {
      tokens.push({ text: piece, kind: 'variable' })
      return
    }
    // A name called with `(` is a function (`min(`, `sqrt(`), never a unit
    if (IDENTIFIER_RE.test(piece) && pieces[i + 1] === '(') {
      tokens.push({ text: piece, kind: 'plain' })
      return
    }
    if (DATE_WORDS.has(piece.toLowerCase())) {
      tokens.push({ text: piece, kind: 'unit' })
      return
    }
    if (isUnitWord(piece)) {
      tokens.push({ text: piece, kind: 'unit' })
      return
    }
    const rate = splitRate(piece)
    if (rate) {
      tokens.push(...rate)
      return
    }
    tokens.push({ text: piece, kind: 'plain' })
  })
  return tokens
}
