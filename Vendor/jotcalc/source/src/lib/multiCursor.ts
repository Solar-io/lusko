/**
 * Multi-cursor editing math (Option/Alt-drag "column edit").
 *
 * The textarea holds one selection, so the extra cursors are modelled here as
 * a sorted, duplicate-free list of caret offsets into the sheet text. Every
 * function is pure: text and offsets in, new text and offsets out. Cursors are
 * plain carets (no selections), and no edit joins or splits lines, except a
 * paste whose text itself contains line breaks.
 */

export type Cursors = readonly number[]
export type CursorEdit = { content: string; cursors: number[] }

/** Offset of each line's start. */
function lineStarts(content: string): number[] {
  const starts = [0]
  for (let i = 0; i < content.length; i += 1) if (content[i] === '\n') starts.push(i + 1)
  return starts
}

function lineOf(starts: number[], offset: number): number {
  let line = 0
  for (let i = 1; i < starts.length; i += 1) {
    if (starts[i] <= offset) line = i
    else break
  }
  return line
}

function lineEnd(content: string, starts: number[], line: number): number {
  return line + 1 < starts.length ? starts[line + 1] - 1 : content.length
}

/** Sort and drop duplicates. */
export function normalizeCursors(cursors: Cursors): number[] {
  return [...new Set(cursors)].sort((a, b) => a - b)
}

/**
 * One cursor on every line from `fromLine` to `toLine` (either order), all at
 * `col`; a line shorter than that gets its cursor at its end.
 */
export function cursorsInColumn(content: string, fromLine: number, toLine: number, col: number): number[] {
  const starts = lineStarts(content)
  const first = Math.max(0, Math.min(fromLine, toLine))
  const last = Math.min(starts.length - 1, Math.max(fromLine, toLine))
  const out: number[] = []
  for (let line = first; line <= last; line += 1) {
    out.push(starts[line] + Math.min(Math.max(col, 0), lineEnd(content, starts, line) - starts[line]))
  }
  return out
}

/** The column whose left edge is nearest to `x`, given the rendered width of a text prefix. */
export function columnAtX(text: string, x: number, widthOf: (prefix: string) => number): number {
  if (x <= 0) return 0
  let prev = 0
  for (let col = 1; col <= text.length; col += 1) {
    const width = widthOf(text.slice(0, col))
    if (x < width) return x - prev < width - x ? col - 1 : col
    prev = width
  }
  return text.length
}

/**
 * Add a cursor on the line above (`-1`) or below (`1`) the outermost cursor in
 * that direction, at that cursor's column. Unchanged at the sheet's edge.
 */
export function addCursorVertically(content: string, cursors: Cursors, direction: -1 | 1): number[] {
  const sorted = normalizeCursors(cursors)
  if (sorted.length === 0) return sorted
  const starts = lineStarts(content)
  const edge = direction === -1 ? sorted[0] : sorted[sorted.length - 1]
  const line = lineOf(starts, edge)
  const target = line + direction
  if (target < 0 || target >= starts.length) return sorted
  const col = edge - starts[line]
  return normalizeCursors([...sorted, starts[target] + Math.min(col, lineEnd(content, starts, target) - starts[target])])
}

type Replacement = { from: number; to: number; text: string }

/** Apply non-overlapping replacements (sorted by offset); each cursor lands after its text. */
function replaceAll(content: string, reps: Replacement[]): CursorEdit {
  let out = ''
  let at = 0
  let shift = 0
  const cursors: number[] = []
  for (const { from, to, text } of reps) {
    out += content.slice(at, from) + text
    at = to
    cursors.push(from + text.length + shift)
    shift += text.length - (to - from)
  }
  return { content: out + content.slice(at), cursors: normalizeCursors(cursors) }
}

/** Type `text` at every cursor. */
export function insertAtCursors(content: string, cursors: Cursors, text: string): CursorEdit {
  return replaceAll(
    content,
    normalizeCursors(cursors).map((c) => ({ from: c, to: c, text })),
  )
}

/** Backspace at every cursor; a cursor at the start of its line does nothing (lines are never joined). */
export function backspaceAtCursors(content: string, cursors: Cursors): CursorEdit {
  const reps = normalizeCursors(cursors).map((c) =>
    c > 0 && content[c - 1] !== '\n' ? { from: c - 1, to: c, text: '' } : { from: c, to: c, text: '' },
  )
  return replaceAll(content, reps)
}

/** Delete at every cursor; a cursor at the end of its line does nothing. */
export function deleteAtCursors(content: string, cursors: Cursors): CursorEdit {
  const reps = normalizeCursors(cursors).map((c) =>
    c < content.length && content[c] !== '\n' ? { from: c, to: c + 1, text: '' } : { from: c, to: c, text: '' },
  )
  return replaceAll(content, reps)
}

/**
 * Paste at every cursor. When the clipboard has exactly as many lines as there
 * are cursors, each cursor gets one line (top to bottom); otherwise each gets
 * the whole text.
 */
export function pasteAtCursors(content: string, cursors: Cursors, clipboard: string): CursorEdit {
  const sorted = normalizeCursors(cursors)
  const text = clipboard.replace(/\r\n?/g, '\n')
  const parts = text.split('\n')
  if (parts.length > 1 && parts[parts.length - 1] === '') parts.pop()
  const perLine = parts.length === sorted.length && parts.length > 1
  return replaceAll(
    content,
    sorted.map((c, i) => ({ from: c, to: c, text: perLine ? parts[i] : text })),
  )
}

export type CursorMove = 'left' | 'right' | 'up' | 'down' | 'home' | 'end'

/** Move every cursor. Moves stay on the sheet and (left/right) on the line; cursors that meet merge. */
export function moveCursors(content: string, cursors: Cursors, move: CursorMove): number[] {
  const starts = lineStarts(content)
  return normalizeCursors(
    cursors.map((c) => {
      const line = lineOf(starts, c)
      const start = starts[line]
      const end = lineEnd(content, starts, line)
      switch (move) {
        case 'left':
          return Math.max(c - 1, start)
        case 'right':
          return Math.min(c + 1, end)
        case 'home':
          return start
        case 'end':
          return end
        case 'up':
        case 'down': {
          const target = line + (move === 'up' ? -1 : 1)
          if (target < 0 || target >= starts.length) return c
          return starts[target] + Math.min(c - start, lineEnd(content, starts, target) - starts[target])
        }
      }
    }),
  )
}
