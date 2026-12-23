import { insideCalls, insideQuotes, normalizeEdit } from './normalizeInput'
import type { NormalizeOptions } from './normalizeInput'

/**
 * The single input pipeline for the ledger (build plan 1.7). Typing, the
 * phone keypad, the token strip, palette Insert, example rows and
 * autocomplete all build a raw string and pass it through `applyEdit`, so a
 * keypad `*` becomes ` × ` exactly as a typed one does.
 *
 * Everything here is pure: text and offsets in, text and offset out.
 */

export type EditResult = { content: string; caret: number }

/**
 * Run the on-type auto-expand over `raw` and carry the caret with it. The
 * caret is mapped through the transform of its own prefix: spacing, Unicode
 * operators and thousands separators inserted BEFORE the caret push it along
 * (`normalizeEdit`).
 */
export function applyEdit(raw: string, caret: number, options: EditOptions = {}): EditResult {
  return normalizeEdit(raw, caret, options)
}

/**
 * `removed`: the edit took text away (Backspace, Delete, cut, or typing over
 * a selection). A grouped number the caret is in is then regrouped
 * (`10,000` → Backspace → `1,000`); after plain typing it is not, so a comma
 * someone types (`1,5`) is never silently dropped.
 */
export type EditOptions = Omit<NormalizeOptions, 'heldTail'>

/**
 * The run of digits and commas around `offset`, when it is a number the
 * editor grouped: every group after the first is exactly three digits, it is
 * not glued to a word or a decimal point, and it is not inside a function
 * call's brackets (where a comma may separate arguments, ADR-20260930-011).
 * `1,5` someone typed is not one.
 */
function isGroupedRunAt(content: string, offset: number): boolean {
  let start = offset
  while (start > 0 && /[\d,]/.test(content[start - 1])) start -= 1
  let end = offset
  while (end < content.length && /[\d,]/.test(content[end])) end += 1
  if (!/^\d{1,3}(?:,\d{3})+$/.test(content.slice(start, end))) return false
  if (start > 0 && /[\w.]/.test(content[start - 1])) return false
  const lineStart = content.lastIndexOf('\n', start - 1) + 1
  const lineEnd = content.indexOf('\n', end)
  const line = content.slice(lineStart, lineEnd === -1 ? content.length : lineEnd)
  // Inside double quotes a comma is text someone typed, never a group comma
  if (insideQuotes(line)(start - lineStart)) return false
  return !insideCalls(content.slice(lineStart, end))(start - lineStart)
}

/** True when `content[index]` is a comma the editor put in a grouped number. */
function isGroupComma(content: string, index: number): boolean {
  return content[index] === ',' && isGroupedRunAt(content, index)
}

/**
 * Replace the selection `[start, end)` with `text`; the caret lands after it.
 * A `.` typed inside a grouped number makes what comes before it the whole
 * part, regrouped (`10,0|00` then `.` is `100.00`, caret after the point):
 * left as typed it would read `10,0.00`, which is no number.
 */
export function insertText(content: string, start: number, end: number, text: string): EditResult {
  const raw = content.slice(0, start) + text + content.slice(end)
  const pointInGroup = start === end && text === '.' && isGroupedRunAt(content, start)
  return applyEdit(raw, start + text.length, { removed: start !== end || pointInGroup })
}

/**
 * Backspace: remove the selection, or the one character before a collapsed
 * caret. A group comma is not a character anyone typed, so Backspace just
 * after one removes just that comma (`1,|000` gives `1000`); the number is
 * regrouped by the next edit.
 */
export function deleteBackward(content: string, start: number, end: number): EditResult {
  const from = Math.min(start, end)
  const to = Math.max(start, end)
  if (from !== to) return applyEdit(content.slice(0, from) + content.slice(to), from, { removed: true })
  if (from === 0) return { content, caret: 0 }
  // Just the comma: left as the person asked, regrouped on the next edit
  if (isGroupComma(content, from - 1)) return { content: content.slice(0, from - 1) + content.slice(from), caret: from - 1 }
  return applyEdit(content.slice(0, from - 1) + content.slice(from), from - 1, { removed: true })
}

/**
 * Forward Delete: remove the selection, or the one character after a
 * collapsed caret. Before a group comma it removes just that comma
 * (`1|,000` gives `1000`), for the same reason as Backspace.
 */
export function deleteForward(content: string, start: number, end: number): EditResult {
  const from = Math.min(start, end)
  const to = Math.max(start, end)
  if (from !== to) return applyEdit(content.slice(0, from) + content.slice(to), from, { removed: true })
  if (from >= content.length) return { content, caret: from }
  // Just the comma: left as the person asked, regrouped on the next edit
  if (isGroupComma(content, from)) return { content: content.slice(0, from) + content.slice(from + 1), caret: from }
  return applyEdit(content.slice(0, from) + content.slice(from + 1), from, { removed: true })
}

/**
 * What the ledger textarea's `change` event means, routed through the same
 * functions as every other edit. The textarea has already applied the key:
 * `value` and `caret` are its new text and caret; `before` and the selection
 * are what it held. A one-character Backspace or Delete goes through
 * `deleteBackward` / `deleteForward` (so a group comma is stepped over);
 * typing, paste and cut go through `insertText` (a cut inserts nothing).
 * Anything else (a word deleted with ⌥⌫, an IME commit) runs the pipeline on
 * the new text as it is.
 */
export function changeEdit(
  before: string,
  selectionStart: number,
  selectionEnd: number,
  value: string,
  caret: number,
): EditResult {
  const from = Math.min(selectionStart, selectionEnd)
  const to = Math.max(selectionStart, selectionEnd)
  if (from === to && value.length === before.length - 1) {
    if (caret === from - 1 && value === before.slice(0, from - 1) + before.slice(from)) {
      return deleteBackward(before, from, from)
    }
    if (caret === from && value === before.slice(0, from) + before.slice(from + 1)) {
      return deleteForward(before, from, from)
    }
  }
  if (caret >= from) {
    const inserted = value.slice(from, caret)
    if (value === before.slice(0, from) + inserted + before.slice(to)) return insertText(before, from, to, inserted)
  }
  return applyEdit(value, caret, { removed: from !== to || value.length < before.length })
}

const PREPEND_OPERATORS = new Set(['+', '-', '*', '/'])

/** The parts of a keydown the prepend rule reads (a React or DOM KeyboardEvent fits). */
export type PrependKey = { key: string; metaKey?: boolean; ctrlKey?: boolean; altKey?: boolean }

/** The parts of an engine line result the prepend rule reads (`LineResult` fits). */
export type PrependLine = { type: string; value?: number; error?: string; kind?: string }

/** A line whose result is a number a following line can continue from. */
function hasNumericValue(line: PrependLine | undefined): boolean {
  return (
    line !== undefined &&
    line.type === 'calc' &&
    !line.error &&
    line.kind !== 'date' &&
    typeof line.value === 'number' &&
    Number.isFinite(line.value)
  )
}

/**
 * Typing an operator on an empty line continues from the result above it:
 * `+` below a valued line 12 gives the text `line12 + ` to insert in its
 * place. The trailing space makes the next operand read as binary
 * (`line12 + 5`), not unary (`line12 +5`).
 *
 * It applies only when the caret's whole line is empty (whitespace only), no
 * ⌘/Ctrl/Alt modifier is held (⌘/ is a shortcut, never text), and some line
 * above the caret has a numeric value; the nearest such line is referenced.
 * `results` are the engine's line results, index-aligned with the lines.
 * Returns null when the rule does not apply and the key should be typed as usual.
 */
export function operatorPrepend(
  content: string,
  pos: number,
  press: PrependKey,
  results: readonly PrependLine[] | null | undefined,
): string | null {
  if (!PREPEND_OPERATORS.has(press.key) || press.metaKey || press.ctrlKey || press.altKey) return null
  if (!results) return null
  const lineStart = content.lastIndexOf('\n', Math.max(0, pos - 1)) + 1
  const nextBreak = content.indexOf('\n', pos)
  const lineEnd = nextBreak === -1 ? content.length : nextBreak
  if (content.slice(lineStart, lineEnd).trim() !== '') return null
  const caretLine = content.slice(0, lineStart).split('\n').length - 1
  for (let index = caretLine - 1; index >= 0; index -= 1) {
    if (hasNumericValue(results[index])) return `line${index + 1} ${press.key} `
  }
  return null
}

const ASSIGNED_NAME_RE = /^(\s*[a-zA-Z][a-zA-Z0-9_]*)\s*=(?!=)/

/** Names assigned in the sheet (`name = ...`), unique, in document order. */
export function sheetVariables(lines: readonly string[]): string[] {
  const names = new Set<string>()
  for (const line of lines) {
    const match = line.match(ASSIGNED_NAME_RE)
    if (match) names.add(match[1].trim())
  }
  return Array.from(names)
}
