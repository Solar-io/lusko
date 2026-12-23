/**
 * `lineN` references follow their line (ADR-20260930-003).
 *
 * A reference such as `line12` names a line by its number. When lines are
 * inserted, deleted, moved or pasted, every `lineN` in the sheet is renumbered
 * so it keeps pointing at the same line, as a spreadsheet does with its cell
 * references. A reference whose line was deleted becomes `line0`: line numbers
 * start at 1, so `line0` can never name a line, the engine reports it as an
 * undefined name, and `describeError` words that as "The line this referred to
 * was deleted".
 *
 * Everything here is pure: text in, text out.
 */

/** The number a reference to a deleted line is rewritten to (`line0`). */
export const DELETED_LINE_NUMBER = 0

/**
 * Where each old line went: `mapping[oldIndex]` is its new 0-based index, or
 * null when the line was deleted. Indexes, not line numbers.
 */
export type LineMapping = ReadonlyArray<number | null>

const LINE_REF_RE = /\bline(\d+)\b/g

/**
 * Lines whose text is never rewritten: `//` notes and `#` headings. (The
 * engine has no trailing comments, so a calculation line has no note part.)
 */
function isProse(line: string): boolean {
  const text = line.trimStart()
  return text.startsWith('//') || text.startsWith('#')
}

/** Largest middle block the LCS pass will match line by line (u × v cells). */
const LCS_CELL_LIMIT = 250_000

/**
 * Pair the lines of a changed block. Identical lines are matched first (a
 * longest common subsequence); between two matches, the remaining old and new
 * lines are paired in order, and old lines left over there were deleted. So
 * splitting a line keeps the reference on its first half, and joining two
 * lines keeps the first and deletes the second.
 */
function mapBlock(oldBlock: readonly string[], newBlock: readonly string[]): Array<number | null> {
  const u = oldBlock.length
  const v = newBlock.length
  const result: Array<number | null> = new Array(u).fill(null)
  if (u === 0 || v === 0) return result

  const anchors: Array<[number, number]> = []
  if (u * v <= LCS_CELL_LIMIT) {
    // lengths[i][j] = LCS of oldBlock[i..] and newBlock[j..]
    const lengths: Uint32Array[] = Array.from({ length: u + 1 }, () => new Uint32Array(v + 1))
    for (let i = u - 1; i >= 0; i -= 1) {
      for (let j = v - 1; j >= 0; j -= 1) {
        lengths[i][j] =
          oldBlock[i] === newBlock[j] ? lengths[i + 1][j + 1] + 1 : Math.max(lengths[i + 1][j], lengths[i][j + 1])
      }
    }
    let i = 0
    let j = 0
    while (i < u && j < v) {
      if (oldBlock[i] === newBlock[j]) {
        anchors.push([i, j])
        i += 1
        j += 1
      } else if (lengths[i + 1][j] >= lengths[i][j + 1]) i += 1
      else j += 1
    }
  }
  anchors.push([u, v])

  let oldFrom = 0
  let newFrom = 0
  for (const [oldAnchor, newAnchor] of anchors) {
    const pairs = Math.min(oldAnchor - oldFrom, newAnchor - newFrom)
    for (let k = 0; k < pairs; k += 1) result[oldFrom + k] = newFrom + k
    if (oldAnchor < u) result[oldAnchor] = newAnchor
    oldFrom = oldAnchor + 1
    newFrom = newAnchor + 1
  }
  return result
}

/**
 * Work out where each line of `before` went in `after`.
 *
 * Only a change in the NUMBER of lines moves anything: with the same count,
 * every line stays where it is (typing inside a line, or a paste that replaces
 * lines one for one). Otherwise the unchanged lines above and below the edit
 * keep their identity and the block between them is paired by `mapBlock`.
 *
 * @param editLine 0-based line (in `before`) where the edit started, when the
 *   caller knows it. Unchanged lines are only matched from the top up to this
 *   line, which settles the ambiguous case of identical neighbours (deleting
 *   one of two identical lines deletes the one the edit was on).
 */
export function mapLines(before: string, after: string, editLine?: number): LineMapping {
  const oldLines = before.split('\n')
  const newLines = after.split('\n')
  if (oldLines.length === newLines.length) return oldLines.map((_, index) => index)

  const maxPrefix = Math.min(oldLines.length, newLines.length, editLine ?? Number.POSITIVE_INFINITY)
  let prefix = 0
  while (prefix < maxPrefix && oldLines[prefix] === newLines[prefix]) prefix += 1

  let suffix = 0
  const maxSuffix = Math.min(oldLines.length, newLines.length) - prefix
  while (
    suffix < maxSuffix &&
    oldLines[oldLines.length - 1 - suffix] === newLines[newLines.length - 1 - suffix]
  ) {
    suffix += 1
  }

  const mapping: Array<number | null> = []
  for (let i = 0; i < prefix; i += 1) mapping.push(i)
  const block = mapBlock(
    oldLines.slice(prefix, oldLines.length - suffix),
    newLines.slice(prefix, newLines.length - suffix),
  )
  for (const target of block) mapping.push(target === null ? null : target + prefix)
  const shift = newLines.length - oldLines.length
  for (let i = oldLines.length - suffix; i < oldLines.length; i += 1) mapping.push(i + shift)
  return mapping
}

/** The mapping for a gutter drag: line `from` moves to index `to` (0-based). */
export function moveMapping(lineCount: number, from: number, to: number): LineMapping {
  const order = Array.from({ length: lineCount }, (_, index) => index)
  const [moved] = order.splice(from, 1)
  order.splice(to, 0, moved)
  const mapping: number[] = new Array(lineCount)
  order.forEach((oldIndex, newIndex) => {
    mapping[oldIndex] = newIndex
  })
  return mapping
}

/** True when the mapping moves or deletes some line. */
export function isIdentity(mapping: LineMapping): boolean {
  return mapping.every((target, index) => target === index)
}

/**
 * Rewrite every `lineN` reference in `text` through `mapping`.
 *
 * @param rewritable which lines of `text` may be rewritten (default: all).
 *   Lines the user has just typed or pasted keep what they say: only lines
 *   that were already in the sheet carry references to renumber.
 *
 * `//` notes and `#` headings are never touched. A reference to a line that
 * no longer exists becomes `line0`; a reference past the end of the old sheet
 * (it named nothing before either) and `line0` itself are left alone.
 */
export function renumberReferences(
  text: string,
  mapping: LineMapping,
  rewritable?: (lineIndex: number) => boolean,
): string {
  if (isIdentity(mapping)) return text
  return text
    .split('\n')
    .map((line, index) => (rewritable && !rewritable(index) ? line : rewriteLine(line, mapping)))
    .join('\n')
}

/** One line's references rewritten through `mapping` (notes and headings are left alone). */
function rewriteLine(line: string, mapping: LineMapping): string {
  if (isProse(line)) return line
  return line.replace(LINE_REF_RE, (whole, digits: string) => {
    const oldIndex = Number(digits) - 1
    if (oldIndex < 0 || oldIndex >= mapping.length) return whole
    const target = mapping[oldIndex]
    return `line${target === null ? DELETED_LINE_NUMBER : target + 1}`
  })
}

export type RenumberResult = { content: string; caret: number }

/**
 * The whole step for an edit: `after` with its references renumbered for the
 * lines that moved between `before` and `after`, and the caret carried over
 * the rewrite (`line9` becoming `line10` before the caret pushes it along).
 * Only lines that came from `before` are rewritten; a line that is new in
 * `after` (typed or pasted) keeps its text.
 *
 * @param caret offset in `after`
 * @param editLine see `mapLines`
 */
export function renumberAfterEdit(before: string, after: string, caret: number, editLine?: number): RenumberResult {
  const mapping = mapLines(before, after, editLine)
  if (isIdentity(mapping)) return { content: after, caret }
  const carried = new Set<number>()
  for (const target of mapping) if (target !== null) carried.add(target)

  const lines = after.split('\n')
  const out: string[] = []
  let nextCaret = caret
  let start = 0
  for (let index = 0; index < lines.length; index += 1) {
    const line = lines[index]
    const next = carried.has(index) ? rewriteLine(line, mapping) : line
    out.push(next)
    const end = start + line.length
    if (next !== line) {
      // Only the part before the caret moves it.
      if (end < caret) nextCaret += next.length - line.length
      else if (caret >= start) {
        nextCaret += rewriteLine(line.slice(0, caret - start), mapping).length - (caret - start)
      }
    }
    start = end + 1
  }
  return { content: out.join('\n'), caret: nextCaret }
}

/** The whole step for a gutter drag: move the line, then renumber every reference. */
export function moveLine(text: string, from: number, to: number): string {
  const lines = text.split('\n')
  if (from === to || from < 0 || to < 0 || from >= lines.length || to >= lines.length) return text
  const [moved] = lines.splice(from, 1)
  lines.splice(to, 0, moved)
  return renumberReferences(lines.join('\n'), moveMapping(lines.length, from, to))
}
