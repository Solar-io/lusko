/**
 * The ledger's undo history (ADR-20260930-003).
 *
 * The browser's own undo cannot be used: the ledger rewrites the textarea's
 * value from code (auto-expand, the renumbering of `lineN` references), and a
 * programmatic value write leaves the native history out of step with the
 * text. So every write through the ledger's single write path records the
 * text and selection it replaced, and ⌘Z / ⇧⌘Z step through those records.
 * One edit and the renumbering it caused are one write, so one ⌘Z takes back
 * both.
 *
 * Pure: a history value in, a new history value out.
 */

export type EditSnapshot = { content: string; selectionStart: number; selectionEnd: number }

/**
 * How an edit came about. Consecutive `type` edits that continue where the
 * last one left the caret, on the same line count, merge into one undo step
 * (a typed word is undone at once, as in a native field). Every other kind is
 * a step of its own.
 */
export type EditKind = 'type' | 'other'

export type EditHistory = {
  past: EditSnapshot[]
  future: EditSnapshot[]
  /** The text the ledger last wrote; anything else means the sheet was changed from outside */
  head: string | null
  /** Caret after the last `type` edit, while typing can still merge into it */
  typingCaret: number | null
}

/** Oldest steps are dropped beyond this many. */
export const HISTORY_LIMIT = 200

export function emptyHistory(head: string | null = null): EditHistory {
  return { past: [], future: [], head, typingCaret: null }
}

const lineCount = (text: string) => text.split('\n').length

/**
 * Record a write. `before` is the document as it was, `after` what the
 * write made it.
 *
 * If `before.content` is not what the ledger last wrote (another sheet was
 * opened, a file was imported into this one), the history starts again from
 * `before`: undo never reaches across a change it did not make.
 */
export function recordEdit(
  history: EditHistory,
  before: EditSnapshot,
  after: EditSnapshot,
  kind: EditKind,
): EditHistory {
  if (before.content === after.content) return history
  const base = history.head === before.content ? history : emptyHistory(before.content)
  const merges =
    kind === 'type' &&
    base.typingCaret !== null &&
    base.typingCaret === before.selectionStart &&
    before.selectionStart === before.selectionEnd &&
    lineCount(before.content) === lineCount(after.content) &&
    base.past.length > 0
  const past = merges ? base.past : [...base.past, before].slice(-HISTORY_LIMIT)
  return {
    past,
    future: [],
    head: after.content,
    typingCaret: kind === 'type' && lineCount(before.content) === lineCount(after.content) ? after.selectionStart : null,
  }
}

/** Step back: the snapshot to restore, or null when there is nothing to undo. */
export function undoEdit(
  history: EditHistory,
  current: EditSnapshot,
): { history: EditHistory; snapshot: EditSnapshot } | null {
  if (history.head !== current.content || history.past.length === 0) return null
  const snapshot = history.past[history.past.length - 1]
  return {
    snapshot,
    history: {
      past: history.past.slice(0, -1),
      future: [...history.future, current],
      head: snapshot.content,
      typingCaret: null,
    },
  }
}

/** Step forward again after an undo, or null when there is nothing to redo. */
export function redoEdit(
  history: EditHistory,
  current: EditSnapshot,
): { history: EditHistory; snapshot: EditSnapshot } | null {
  if (history.head !== current.content || history.future.length === 0) return null
  const snapshot = history.future[history.future.length - 1]
  return {
    snapshot,
    history: {
      past: [...history.past, current],
      future: history.future.slice(0, -1),
      head: snapshot.content,
      typingCaret: null,
    },
  }
}
