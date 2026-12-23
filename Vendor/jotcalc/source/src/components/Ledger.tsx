import { useEffect, useId, useLayoutEffect, useMemo, useRef, useState } from 'react'
import type { ChangeEvent, ClipboardEvent, KeyboardEvent, MouseEvent, RefObject, UIEvent } from 'react'
import { selectBooting, useDocumentStore } from '../state/documentStore'
import { useCalcEngine } from '../modules/engine/useCalcEngine'
import { LedgerRow } from './LedgerRow'
import { EmptyState } from './EmptyState'
import { Autocomplete } from './Autocomplete'
import {
  completionOptionId,
  completionQuery,
  completions,
  definingNameOf,
  variableValues,
} from '../lib/completion'
import { changeEdit, deleteBackward, insertText, operatorPrepend, sheetVariables } from '../lib/editPipeline'
import { emptyHistory, recordEdit, redoEdit, undoEdit } from '../lib/editHistory'
import type { EditKind, EditSnapshot } from '../lib/editHistory'
import { FUNCTION_CATALOG } from '../lib/functionCatalog'
import { moveLine, renumberAfterEdit } from '../lib/lineRefs'
import {
  addCursorVertically,
  backspaceAtCursors,
  columnAtX,
  cursorsInColumn,
  deleteAtCursors,
  insertAtCursors,
  moveCursors,
  normalizeCursors,
  pasteAtCursors,
} from '../lib/multiCursor'
import type { CursorEdit, CursorMove } from '../lib/multiCursor'
import { numberAt, replaceNumberAt } from '../lib/scrub'
import { copyTextForRow, rowValue } from '../lib/rowValue'
import { caretPosition, selectAllRange, sheetNameFor } from '../lib/sheetText'
import type { UnitTotal } from '../lib/summary'
import { useSheetSummary } from '../hooks/useSheetSummary'
import { useIsPhone } from '../hooks/useIsPhone'
import { useUiStore } from '../state/uiStore'
import { switchKeyboard } from '../lib/keyboardSwitch'

/**
 * The ledger: rendered rows with a transparent textarea laid over them.
 *
 *   main.ledger            centres the column, paints the editor ground
 *     div.ledger-column    at most 1040px wide; the value rule hangs off it
 *       div.ledger-scroll  the scroller, vertical and horizontal
 *         div.ledger-canvas
 *           LedgerRow *    gutter / expression / number / unit
 *           textarea       covers gutter + expression, never the value cells
 *           EmptyState     examples, only while the sheet is empty (above the textarea)
 *           popups
 *       div.value-rule
 *
 * The contract that keeps the two layers together (build plan section 2):
 * - Every row is exactly --row tall and never wraps; the textarea has the same
 *   line-height and the same text inset (--lg-gutter + --lg-pad).
 * - Tokens change colour and text-decoration only (see SyntaxTokens.tsx).
 * - Geometry lives in the --lg-* variables in index.css and nowhere in
 *   TypeScript.
 * - The caret you see is drawn by the current row from a mirror of the text
 *   before it (LedgerRow.tsx); the textarea's own caret is transparent.
 * - The column is the scroller, so the sticky gutter, the sticky value cells
 *   and the value rule share one reference box. The rule sits outside the
 *   scroller and is offset by the measured scrollbar width (--lg-sbw).
 */

export type LedgerApi = {
  /** Focus the editor with the caret at the start of line 1 */
  focus: () => void
  /**
   * Insert typed text at the caret (replacing a selection) through the same
   * pipeline as typing, then focus the editor with the caret after it.
   */
  insert: (text: string) => void
  /**
   * Delete the selection, or the character before the caret, through the
   * same pipeline (the phone keypad's delete key), and focus the editor.
   */
  backspace: () => void
  /**
   * Put the caret at the start of a line (1-based, clamped to the sheet),
   * focus the editor and bring the line into view. The summary panel's
   * sections and issues jump with it.
   */
  goToLine: (line: number) => void
  /**
   * Copy the caret line's value, exactly what a click on its value cell
   * copies, with the same `Copied` flash on that row. False when the line
   * has nothing to copy.
   */
  copyLineValue: () => boolean
}

type LedgerProps = {
  /** Imperative handle for the shell: focus after opening a sheet, inserts from outside the textarea */
  apiRef?: RefObject<LedgerApi | null>
}

const NO_TOTALS: readonly UnitTotal[] = []

const KEY_MOVES: Partial<Record<string, CursorMove>> = {
  ArrowLeft: 'left',
  ArrowRight: 'right',
  ArrowUp: 'up',
  ArrowDown: 'down',
  Home: 'home',
  End: 'end',
}

/**
 * The ledger's undo history answers only while the ledger is what is being
 * edited: its textarea has focus and no dialog (settings, palette, summary
 * sheet) is open over it. Anything else would change a sheet nobody is looking at.
 */
function historyTarget(textarea: HTMLTextAreaElement): boolean {
  return document.activeElement === textarea && useUiStore.getState().overlay === null
}

export function Ledger({ apiRef }: LedgerProps) {
  const {
    sheetId,
    content,
    lines,
    results,
    selectionStart,
    selectionEnd,
    editorFocused: focused,
    setContent,
    setSheetName,
    setSelection,
    setEditorFocused,
  } = useDocumentStore()
  useCalcEngine()

  const ledgerRef = useRef<HTMLElement>(null)
  const scrollRef = useRef<HTMLDivElement>(null)
  const canvasRef = useRef<HTMLDivElement>(null)
  const textareaRef = useRef<HTMLTextAreaElement>(null)
  /**
   * Selection written from code, to re-apply after the controlled value swap
   * (auto-expand shifts, inserts, undo). While it is set the textarea's own
   * selection is out of date, so `syncSelection` does not copy it back.
   */
  const pendingSelectionRef = useRef<{ start: number; end: number } | null>(null)
  /** Undo history (lib/editHistory.ts); ⌘Z / ⇧⌘Z below */
  const historyRef = useRef(emptyHistory())
  /** Caret offset right after an operator prepend, until the next key (see handleKeyDown) */
  const prependedAtRef = useRef<number | null>(null)
  const scrubRef = useRef<HTMLDivElement>(null)
  /** Set by `copyLineValue`: that row's value cell copies each time `count` changes */
  const [copyRequest, setCopyRequest] = useState<{ line: number; count: number }>({ line: -1, count: 0 })
  /** `line:col` the caret was last scrolled into view at */
  const lastCaretRef = useRef('0:0')

  /**
   * Extra cursors (Option/Alt-drag, lib/multiCursor.ts): caret offsets into
   * `content`, the last one being the textarea's own caret. Only valid for the
   * text and caret they were made for; see `cursors` below.
   */
  const [multi, setMulti] = useState<{ content: string; offsets: number[] } | null>(null)
  const [scrub, setScrub] = useState<{ lineIdx: number; start: number; value: number } | null>(null)
  /**
   * Where the caret was left by the last keystroke that changed the text, or
   * null. Autocomplete only offers while the caret is still there: it opens
   * while typing, and moving the caret (arrows, a click), leaving the editor
   * or pressing Esc puts it away until the next keystroke that edits.
   */
  const [typedAt, setTypedAt] = useState<number | null>(null)
  /** Highlighted suggestion, remembered per fragment (`line:start:fragment`) */
  const [activeSuggestion, setActiveSuggestion] = useState({ key: '', index: 0 })
  const listboxId = useId()

  /** Put text and selection in the store; the layout effect below moves the textarea's selection. */
  const writeDocument = (next: string, start: number, end: number) => {
    pendingSelectionRef.current = { start, end }
    setContent(next)
    setSheetName(sheetNameFor(next))
    setSelection(start, end)
  }

  /**
   * Single write path for every editor-originated content change (typing,
   * Enter, Backspace, paste, inserts from the keypad, examples and palette,
   * reorder, scrub). In order:
   *
   * 1. `lineN` references are renumbered for any lines the edit inserted,
   *    deleted or moved (lib/lineRefs.ts, ADR-20260930-003). `move` is a
   *    gutter drag, whose text is already renumbered by `moveLine`.
   * 2. The write is recorded for undo, text and renumbering together.
   * 3. The sheet is named after its first `#` line (back to `Untitled` when
   *    that line goes).
   *
   * @param editFrom offset where the edit began, when known: it settles which
   *   of two identical neighbouring lines an edit inserted or deleted.
   */
  const applyContent = (
    next: string,
    nextCaret: number,
    { kind = 'other', editFrom, move = false }: { kind?: EditKind; editFrom?: number; move?: boolean } = {},
  ): number => {
    let text = next
    let caretAt = Math.min(Math.max(nextCaret, 0), next.length)
    if (!move) {
      const editLine = editFrom === undefined ? undefined : caretPosition(content, editFrom).line
      const renumbered = renumberAfterEdit(content, next, caretAt, editLine)
      text = renumbered.content
      caretAt = Math.min(Math.max(renumbered.caret, 0), text.length)
    }
    const before: EditSnapshot = { content, selectionStart, selectionEnd }
    historyRef.current = recordEdit(
      historyRef.current,
      before,
      { content: text, selectionStart: caretAt, selectionEnd: caretAt },
      kind,
    )
    writeDocument(text, caretAt, caretAt)
    return caretAt
  }

  /** ⌘Z / ⇧⌘Z: restore the text and selection of a recorded step. */
  const stepHistory = (direction: 'undo' | 'redo') => {
    const current: EditSnapshot = { content, selectionStart, selectionEnd }
    const step = direction === 'undo' ? undoEdit(historyRef.current, current) : redoEdit(historyRef.current, current)
    if (!step) return
    historyRef.current = step.history
    const { snapshot } = step
    writeDocument(snapshot.content, snapshot.selectionStart, snapshot.selectionEnd)
    setTypedAt(null)
    setMulti(null)
  }
  /** The latest `stepHistory`, for the native `beforeinput` listener */
  const stepHistoryRef = useRef(stepHistory)
  useLayoutEffect(() => {
    stepHistoryRef.current = stepHistory
  })

  /** Replace `[start, end)` with text, through the same auto-expand pipeline as typing. */
  const replaceRange = (start: number, end: number, value: string, kind: EditKind = 'other'): number => {
    const edit = insertText(content, start, end, value)
    return applyContent(edit.content, edit.caret, { kind, editFrom: start })
  }

  /** Insert text at the caret (replacing a selection). */
  const insertAtCursor = (value: string): number => {
    const el = textareaRef.current
    const start = el?.selectionStart ?? selectionStart
    return replaceRange(start, el?.selectionEnd ?? start, value)
  }

  const focusStart = () => {
    const textarea = textareaRef.current
    if (!textarea) return
    textarea.focus()
    textarea.setSelectionRange(0, 0)
    setSelection(0)
  }

  /**
   * Insert from outside the textarea: example rows, the palette, the phone
   * keypad and token strip. Only typing opens autocomplete, so an insert
   * never does.
   */
  const insertFromOutside = (text: string) => {
    textareaRef.current?.focus()
    insertAtCursor(text)
    setTypedAt(null)
  }

  /** Backspace from outside the textarea (the keypad's delete key). */
  const backspace = () => {
    const el = textareaRef.current
    el?.focus()
    const start = el?.selectionStart ?? selectionStart
    const edit = deleteBackward(content, start, el?.selectionEnd ?? start)
    applyContent(edit.content, edit.caret, { editFrom: edit.caret })
    setTypedAt(null)
  }

  /**
   * Caret to the start of a line. Setting the selection from code fires no
   * `select` event in Chrome, so the store is told directly. The caret
   * effect below scrolls to the caret when it MOVES; a jump to where the caret
   * already is (the reader scrolled away meanwhile) is scrolled here, and a
   * far jump lands mid-screen rather than on the bottom edge.
   */
  const goToLine = (lineNumber: number) => {
    const textarea = textareaRef.current
    if (!textarea) return
    const index = Math.min(Math.max(Math.round(lineNumber) - 1, 0), lines.length - 1)
    let offset = 0
    for (let i = 0; i < index; i += 1) offset += lines[i].length + 1
    textarea.focus({ preventScroll: true })
    textarea.setSelectionRange(offset, offset)
    setSelection(offset)
    const row = canvasRef.current?.querySelectorAll('.ledger-row')[index]
    const port = scrollRef.current
    if (!row || !port) return
    const rowBox = row.getBoundingClientRect()
    const portBox = port.getBoundingClientRect()
    if (rowBox.top < portBox.top || rowBox.bottom > portBox.top + port.clientHeight) {
      row.scrollIntoView?.({ block: 'center' })
    }
    port.scrollLeft = 0
  }

  // Another sheet was loaded (opened, created, deleted, imported): writing its
  // text into the textarea moved the native caret to the end, so put it back
  // where the store says it is, or the next keystroke lands somewhere else.
  useLayoutEffect(() => {
    const textarea = textareaRef.current
    if (!textarea) return
    const { selectionStart: start, selectionEnd: end } = useDocumentStore.getState()
    textarea.setSelectionRange(Math.min(start, textarea.value.length), Math.min(end, textarea.value.length))
    // Undo belongs to one sheet.
    historyRef.current = emptyHistory()
  }, [sheetId])

  // The value rule sits outside the scroller, so it has to step in by the
  // width of the scroller's vertical scrollbar to stay on the sticky value
  // cells' left edge. Measured, because it is 0 with overlay scrollbars.
  useEffect(() => {
    const ledger = ledgerRef.current
    const scroll = scrollRef.current
    if (!ledger || !scroll) return
    const write = () => {
      ledger.style.setProperty('--lg-sbw', `${scroll.offsetWidth - scroll.clientWidth}px`)
    }
    write()
    if (typeof ResizeObserver === 'undefined') return
    const observer = new ResizeObserver(write)
    observer.observe(scroll)
    if (canvasRef.current) observer.observe(canvasRef.current)
    return () => observer.disconnect()
  }, [])

  const caret = useMemo(() => caretPosition(content, selectionStart), [content, selectionStart])
  const hasSelection = selectionEnd !== selectionStart
  // More than one cursor, and only while nothing else has touched the text or
  // moved the textarea's caret since they were set.
  const cursors =
    multi &&
    multi.offsets.length > 1 &&
    multi.content === content &&
    !hasSelection &&
    multi.offsets[multi.offsets.length - 1] === selectionStart
      ? multi.offsets
      : null
  const extraCarets = useMemo(() => {
    const byLine = new Map<number, number[]>()
    if (!cursors) return byLine
    for (const offset of cursors.slice(0, -1)) {
      const { line, col } = caretPosition(content, offset)
      byLine.set(line, [...(byLine.get(line) ?? []), col])
    }
    return byLine
  }, [cursors, content])
  const showCaret = focused && !hasSelection
  // A selection across lines has no one current row (Main artboard: lines 6
  // and 7 selected, neither tinted).
  const selectionSpansLines = hasSelection && content.slice(selectionStart, selectionEnd).includes('\n')

  // Keep the caret where it can be seen. The browser already scrolls the
  // textarea's own (transparent) caret into the scrollport, but the scrollport
  // includes the strips under the sticky gutter and the sticky value cells, so
  // at the end of a long line the text being typed would slide under the value
  // column. The rendered caret is a real element, and `.ledger-scroll` has
  // scroll padding for exactly those two strips.
  //
  // The caret's scroll margin (index.css) asks for its whole row. This also
  // covers moves the browser knows nothing about (code setting the selection),
  // where it would not scroll at all.
  //
  // Only when the caret MOVES: focus coming back to the editor (another
  // window, a dialog closing) must not yank a sheet the reader had scrolled.
  useLayoutEffect(() => {
    const position = `${caret.line}:${caret.col}`
    const moved = lastCaretRef.current !== position
    lastCaretRef.current = position
    if (!moved || !showCaret) return
    const caretElement = canvasRef.current?.querySelector('.ledger-caret')
    caretElement?.scrollIntoView?.({ block: 'nearest', inline: 'nearest' })
  }, [showCaret, caret.line, caret.col])

  const variableNames = useMemo(() => sheetVariables(lines), [lines])
  const knownVariables = useMemo(() => new Set(variableNames), [variableNames])

  // Only the caret line can be "still being typed" (build plan 1.4); the
  // summary panel reads the same hook, so the two always agree on it.
  const { summary, pendingLine } = useSheetSummary()

  // Section totals for the `##` heading rows: per unit, from the numbers the
  // rows display (lib/summary.ts), keyed by the heading's 1-based line number.
  const sectionTotals = useMemo(() => {
    const byLine = new Map<number, readonly UnitTotal[]>()
    for (const section of summary?.sections ?? []) byLine.set(section.line, section.totals)
    return byLine
  }, [summary])

  /**
   * Auto-expand on type (lib/editPipeline `changeEdit`): the caret is carried
   * through the transform; without that the controlled-value swap would throw
   * it to the end.
   */
  const handleChange = (event: ChangeEvent<HTMLTextAreaElement>) => {
    const rawCaret = event.target.selectionStart ?? 0
    // The key the textarea applied, re-run through the pipeline from the text
    // it was applied to: Backspace and Delete step over a group comma, and
    // Backspace, Delete, cut or typing over a selection regroup the number
    // the caret is in (`10,000` → Backspace → `1,000`).
    const edit = changeEdit(content, selectionStart, selectionEnd, event.target.value, rawCaret)
    // The edit began at the old selection start, or (Backspace) just before
    // where the caret now is.
    const caretAt = applyContent(edit.content, edit.caret, {
      kind: 'type',
      editFrom: Math.min(selectionStart, selectionEnd, rawCaret),
    })
    setTypedAt(caretAt)
  }

  // ── Autocomplete (A1, A2) ──
  // What the identifier being typed could be: lib/completion decides, the
  // popup (Autocomplete.tsx) renders, and the keys are handled here so focus
  // never leaves the textarea.
  const variables = useMemo(() => (results ? variableValues(results.lines) : []), [results])
  const completion = useMemo(() => {
    if (!focused || hasSelection || cursors || typedAt !== selectionStart) return null
    const line = lines[caret.line] ?? ''
    const query = completionQuery(line, caret.col)
    if (!query) return null
    const items = completions(query.fragment, variables, FUNCTION_CATALOG, definingNameOf(line))
    if (items.length === 0) return null
    return { ...query, line: caret.line, items, key: `${caret.line}:${query.start}:${query.fragment}` }
  }, [focused, hasSelection, cursors, typedAt, selectionStart, lines, caret, variables])
  const activeIndex =
    completion && activeSuggestion.key === completion.key
      ? Math.min(activeSuggestion.index, completion.items.length - 1)
      : 0

  /** Replace the typed fragment with the suggestion; the popup closes. */
  const pickSuggestion = (index: number) => {
    const item = completion?.items[index]
    if (!completion || !item) return
    let lineStart = 0
    for (let i = 0; i < completion.line; i += 1) lineStart += lines[i].length + 1
    replaceRange(lineStart + completion.start, lineStart + caret.col, item.insert)
    setTypedAt(null)
  }

  /**
   * The popup's keys, only while it is open; otherwise every key falls through
   * to the textarea (↑↓ move the caret, Tab leaves, Esc does nothing). Enter
   * is never taken: it stays a newline.
   */
  const handleSuggestionKey = (event: KeyboardEvent<HTMLTextAreaElement>): boolean => {
    if (!completion || event.nativeEvent.isComposing) return false
    const count = completion.items.length
    const plain = !event.shiftKey && !event.altKey && !event.metaKey && !event.ctrlKey
    const move = (index: number) => setActiveSuggestion({ key: completion.key, index: (index + count) % count })
    if (event.key === 'ArrowDown' && plain) move(activeIndex + 1)
    else if (event.key === 'ArrowUp' && plain) move(activeIndex - 1)
    else if (event.key === 'Tab' && plain) pickSuggestion(activeIndex)
    else if (event.key === 'Escape') {
      // Dismissed until the next keystroke that edits the fragment.
      setTypedAt(null)
      event.stopPropagation()
    } else return false
    event.preventDefault()
    return true
  }

  // React writes the transformed value during the commit; re-apply the
  // selection afterwards (value writes reset it to the end). Every render, not
  // only when the text changes: an undo can restore the same text with a
  // different selection.
  useLayoutEffect(() => {
    const next = pendingSelectionRef.current
    if (next == null) return
    pendingSelectionRef.current = null
    textareaRef.current?.setSelectionRange(next.start, next.end)
  })

  /**
   * Mirror the textarea's selection into the store: both ends (the status bar
   * sums a selection).
   *
   * Not while a selection written from code is waiting for the commit. React
   * fires `onSelect` for the keydown itself, after its `onKeyDown`: when that
   * handler inserted text (Tab taking a suggestion, an operator prepend), the
   * textarea still holds the old text and caret at that moment, and copying
   * them would draw the caret in the old place for a frame.
   */
  const syncSelection = (event: UIEvent<HTMLTextAreaElement>) => {
    if (pendingSelectionRef.current !== null) return
    const el = event.currentTarget
    setSelection(el.selectionStart, el.selectionEnd)
  }

  /** ⌘Z undoes, ⇧⌘Z (and Ctrl+Y) redoes: the ledger's own history, never the browser's. */
  const handleHistoryKey = (event: KeyboardEvent<HTMLTextAreaElement>): boolean => {
    if (!(event.metaKey || event.ctrlKey) || event.altKey) return false
    if (!historyTarget(event.currentTarget)) return false
    const key = event.key.toLowerCase()
    if (key === 'z') stepHistory(event.shiftKey ? 'redo' : 'undo')
    else if (key === 'y' && event.ctrlKey && !event.metaKey && !event.shiftKey) stepHistory('redo')
    else return false
    event.preventDefault()
    return true
  }

  /** Make `offsets` the cursors (one offset = a plain caret); the last is the textarea's caret. */
  const setCursors = (offsets: number[]) => {
    const primary = offsets[offsets.length - 1]
    const el = textareaRef.current
    el?.setSelectionRange(primary, primary)
    setSelection(primary, primary)
    setMulti(offsets.length > 1 ? { content, offsets } : null)
    setTypedAt(null)
  }

  /** An edit made at every cursor goes through the single write path as typing, so one burst is one undo step. */
  const applyCursorEdit = (edit: CursorEdit) => {
    if (edit.content === content) {
      setCursors(edit.cursors)
      return
    }
    const primary = edit.cursors[edit.cursors.length - 1]
    // Line numbers shift when lines come or go; keep it simple and fall back to one cursor.
    const sameLines = edit.content.split('\n').length === lines.length
    applyContent(edit.content, primary, { kind: 'type' })
    setMulti(sameLines && edit.cursors.length > 1 ? { content: edit.content, offsets: edit.cursors } : null)
    setTypedAt(null)
  }

  /** Option/Alt+Shift+Up/Down adds a cursor; with several cursors, typing, deleting and moving apply to all. */
  const handleMultiKey = (event: KeyboardEvent<HTMLTextAreaElement>): boolean => {
    if (event.nativeEvent.isComposing) return false
    const el = event.currentTarget
    const { key } = event
    if (event.altKey && event.shiftKey && !event.metaKey && !event.ctrlKey && (key === 'ArrowUp' || key === 'ArrowDown')) {
      if (el.selectionStart !== el.selectionEnd) return false
      const base = cursors ?? [el.selectionStart]
      setCursors(addCursorVertically(content, base, key === 'ArrowUp' ? -1 : 1))
      event.preventDefault()
      return true
    }
    if (!cursors) return false
    const bare = !event.altKey && !event.ctrlKey && !event.metaKey && !event.shiftKey
    if (key === 'Escape') {
      setMulti(null)
      event.preventDefault()
      event.stopPropagation()
      return true
    }
    if (key === 'Enter') {
      setMulti(null)
      return false
    }
    // Cmd+Left / Cmd+Right are Home / End on a Mac.
    const lineEdge =
      event.metaKey && !event.altKey && !event.ctrlKey && !event.shiftKey && (key === 'ArrowLeft' || key === 'ArrowRight')
    const move = KEY_MOVES[key]
    if (move && (bare || lineEdge)) {
      setCursors(moveCursors(content, cursors, lineEdge ? (key === 'ArrowLeft' ? 'home' : 'end') : move))
      event.preventDefault()
      return true
    }
    if ((key === 'Backspace' || key === 'Delete') && bare) {
      applyCursorEdit(key === 'Backspace' ? backspaceAtCursors(content, cursors) : deleteAtCursors(content, cursors))
      event.preventDefault()
      return true
    }
    if (key.length === 1 && !event.ctrlKey && !event.metaKey) {
      applyCursorEdit(insertAtCursors(content, cursors, key))
      event.preventDefault()
      return true
    }
    // Any other navigation or word-wise key acts on the textarea's own caret alone.
    if (move || key === 'Backspace' || key === 'Delete') setMulti(null)
    return false
  }

  const handlePaste = (event: ClipboardEvent<HTMLTextAreaElement>) => {
    if (!cursors) return
    event.preventDefault()
    applyCursorEdit(pasteAtCursors(content, cursors, event.clipboardData.getData('text/plain')))
  }

  /**
   * Option/Alt-drag down (or up) the editor: a cursor on every line crossed, at
   * the column under the pointer (a short line gets its cursor at its end).
   * Measured from the textarea's own font, which is what draws the text.
   */
  const handleMouseDown = (event: MouseEvent<HTMLTextAreaElement>) => {
    if (event.button !== 0) return
    const altAtStart = event.altKey
    if (!altAtStart && multi) setMulti(null)
    const el = event.currentTarget
    const style = getComputedStyle(el)
    const ctx = document.createElement('canvas').getContext('2d')
    if (!ctx) return
    const rowHeight = canvasRef.current?.querySelector('.ledger-row')?.getBoundingClientRect().height || 28
    if (altAtStart) {
      event.preventDefault()
      el.focus()
    }
    ctx.font = `${style.fontStyle} ${style.fontWeight} ${style.fontSize} ${style.fontFamily}`
    const lineAt = (y: number) =>
      Math.min(Math.max(Math.floor((y - el.getBoundingClientRect().top) / rowHeight), 0), lines.length - 1)
    const anchor = lineAt(event.clientY)
    const spaceWidth = ctx.measureText(' ').width || 8
    const colAt = (x: number) => {
      const local = x - el.getBoundingClientRect().left - (parseFloat(style.paddingLeft) || 0) + el.scrollLeft
      // Pad the anchor line so a pointer beyond its end still gives a column.
      const padded = lines[anchor] + ' '.repeat(Math.max(0, Math.ceil(local / spaceWidth) + 1))
      return columnAtX(padded, local, (prefix) => ctx.measureText(prefix).width)
    }
    const place = (x: number, y: number) => setCursors(cursorsInColumn(content, anchor, lineAt(y), colAt(x)))
    // Option-click (no drag to another line) adds a cursor where it lands, or
    // removes one already there, keeping the others: the VS Code gesture.
    const existing = cursors ?? [selectionStart]
    const clicked = cursorsInColumn(content, anchor, anchor, colAt(event.clientX))[0]
    let dragged = false
    let last = { x: event.clientX, y: event.clientY }
    // Option pressed after the drag began also switches to column mode: on a
    // real Mac people often press the button first, then reach for Option.
    const onMove = (move: globalThis.MouseEvent) => {
      if (!dragged && (!(altAtStart || move.altKey) || lineAt(move.clientY) === anchor)) return
      dragged = true
      last = { x: move.clientX, y: move.clientY }
      place(move.clientX, move.clientY)
    }
    const onUp = () => {
      document.removeEventListener('mousemove', onMove)
      document.removeEventListener('mouseup', onUp)
      // A drag that began without Option let the browser select text as it
      // went; place the cursors again once that native selection has settled.
      if (dragged && !altAtStart) setTimeout(() => place(last.x, last.y), 0)
      if (dragged || !altAtStart) return
      const toggled = existing.includes(clicked) ? existing.filter((o) => o !== clicked) : [...existing, clicked]
      setCursors(toggled.length ? normalizeCursors(toggled) : [clicked])
    }
    document.addEventListener('mousemove', onMove)
    document.addEventListener('mouseup', onUp)
  }

  const handleKeyDown = (event: KeyboardEvent<HTMLTextAreaElement>) => {
    const el = event.currentTarget
    // Only the very next key after a prepend can be the space it swallows.
    const prependedAt = prependedAtRef.current
    prependedAtRef.current = null
    if (scrub && event.key === 'Escape') {
      event.preventDefault()
      event.stopPropagation()
      closeScrub()
      return
    }
    if (handleSuggestionKey(event) || handleHistoryKey(event) || handleMultiKey(event)) return
    // Select All covers the rows below the sheet name, never the name itself,
    // so typing or deleting over it cannot rename the sheet.
    if (
      event.key.toLowerCase() === 'a' &&
      (event.metaKey || event.ctrlKey) &&
      !event.altKey &&
      !event.shiftKey &&
      !event.nativeEvent.isComposing
    ) {
      const range = selectAllRange(content)
      if (range) {
        event.preventDefault()
        el.setSelectionRange(range[0], range[1])
        setSelection(range[0], range[1])
        return
      }
    }
    // The prepend already ends in a space: a space typed straight after it
    // (`*` then ` 12`) would make two.
    if (
      event.key === ' ' &&
      prependedAt !== null &&
      !event.metaKey &&
      !event.ctrlKey &&
      !event.altKey &&
      el.selectionStart === prependedAt &&
      el.selectionEnd === prependedAt
    ) {
      event.preventDefault()
      return
    }
    // Typing an operator on an empty line prepends the nearest valued line
    // above: `+` on line 13 yields `line12 + `. Never with ⌘/Ctrl/Alt held.
    const prepend = operatorPrepend(content, el.selectionStart ?? 0, event, results?.lines)
    if (prepend !== null) {
      event.preventDefault()
      prependedAtRef.current = insertAtCursor(prepend)
      return
    }
    // Return at the end of a heading, typed on the system keyboard: the next
    // line is most likely numbers, so the app keypad comes back. After the
    // newline has gone in (the key's default action runs after this handler).
    if (
      event.key === 'Enter' &&
      isPhone &&
      keypadMode === 'system' &&
      !event.metaKey &&
      !event.ctrlKey &&
      !event.altKey &&
      !event.shiftKey &&
      !event.nativeEvent.isComposing &&
      el.selectionStart === el.selectionEnd
    ) {
      const { line, col } = caretPosition(content, el.selectionStart ?? 0)
      const text = lines[line] ?? ''
      if (col === text.length && /^#{1,2}\s/.test(text)) setTimeout(() => switchKeyboard('keypad'), 0)
    }
  }

  // The Edit menu's Undo / Redo reach the textarea as `beforeinput`, not as
  // keys: send them to the same history.
  useEffect(() => {
    const textarea = textareaRef.current
    if (!textarea) return
    const onBeforeInput = (event: InputEvent) => {
      if (event.inputType !== 'historyUndo' && event.inputType !== 'historyRedo') return
      // Never the browser's own undo: it would rewrite the text behind the
      // ledger's history. The browser keeps one undo stack per page, so ⌘Z
      // pressed in a dialog (or on a button) lands here too: only step the
      // ledger's history when the ledger is where the person is editing.
      event.preventDefault()
      if (!historyTarget(textarea)) return
      stepHistoryRef.current(event.inputType === 'historyUndo' ? 'undo' : 'redo')
    }
    textarea.addEventListener('beforeinput', onBeforeInput)
    return () => textarea.removeEventListener('beforeinput', onBeforeInput)
  }, [])

  /**
   * Ctrl/cmd-click opens the number scrub for the clicked line. The rendered
   * rows sit under the transparent overlay, so the modifier-click is read on
   * the textarea itself, after the click has placed the caret on that line.
   */
  const handleClick = (event: MouseEvent<HTMLTextAreaElement>) => {
    syncSelection(event)
    if (!event.ctrlKey && !event.metaKey) return
    const pos = event.currentTarget.selectionStart ?? 0
    const { line, col } = caretPosition(content, pos)
    const hit = numberAt(lines[line] ?? '', col)
    if (hit) setScrub({ lineIdx: line, start: hit.start, value: hit.value })
  }

  /** Put the scrub away and give the ledger its focus back, caret where it was. */
  const closeScrub = () => {
    setScrub(null)
    const { selectionStart: start, selectionEnd: end } = useDocumentStore.getState()
    const textarea = textareaRef.current
    if (!textarea) return
    textarea.focus({ preventScroll: true })
    textarea.setSelectionRange(start, end)
  }

  // A press anywhere outside the open scrub puts it away (focus goes where
  // the press lands, as it would anyway).
  const scrubOpen = scrub !== null
  useEffect(() => {
    if (!scrubOpen) return
    const onPointerDown = (event: PointerEvent) => {
      if (event.target instanceof Node && scrubRef.current?.contains(event.target)) return
      setScrub(null)
    }
    document.addEventListener('pointerdown', onPointerDown, true)
    return () => document.removeEventListener('pointerdown', onPointerDown, true)
  }, [scrubOpen])

  const handleScrubChange = (value: number) => {
    if (!scrub) return
    const clone = [...lines]
    clone[scrub.lineIdx] = replaceNumberAt(clone[scrub.lineIdx], scrub.start, value)
    // One undo step for the whole drag: it keeps merging while the caret stays put.
    applyContent(clone.join('\n'), selectionStart, { kind: 'type' })
    setScrub({ ...scrub, value })
  }

  /**
   * Gutter drag-reorder: the line moves and every `lineN` reference follows
   * the lines it named (lib/lineRefs `moveLine`).
   */
  const handleReorder = (from: number, to: number) => {
    if (from === to || Number.isNaN(from) || from < 0 || to < 0 || from >= lines.length || to >= lines.length) {
      return
    }
    applyContent(moveLine(content, from, to), selectionStart, { move: true })
  }

  /** A press on the bare editor ground (beside or below the column) focuses the editor. */
  const handleGroundMouseDown = (event: MouseEvent<HTMLElement>) => {
    if (event.target !== event.currentTarget) return
    event.preventDefault()
    textareaRef.current?.focus()
  }

  // On a phone the in-app keypad is the keyboard: `inputMode="none"` keeps the
  // system one down while the textarea keeps its focus, caret and selection.
  // ABC switches to the system keyboard (keypadMode 'system'), which types
  // straight into the same textarea.
  const isPhone = useIsPhone()
  const keypadMode = useUiStore((state) => state.keypadMode)
  const inputMode = isPhone && keypadMode === 'keypad' ? 'none' : 'text'

  // Until the boot load has opened a sheet the editor is neutral: no
  // placeholder and no examples that the saved sheet would replace.
  const booting = useDocumentStore(selectBooting)
  const blank = content === '' && !booting
  const ghost = blank ? '# Name this sheet' : null
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language

  /** Copy the caret line's value through its value cell (which flashes `Copied`). */
  const copyLineValue = (): boolean => {
    const index = caretPosition(content, selectionStart).line
    const value = rowValue(results?.lines[index], {
      pending: pendingLine === index + 1,
      sectionTotals: sectionTotals.get(index + 1) ?? NO_TOTALS,
      locale,
      sheet: results?.lines,
    })
    if (copyTextForRow(value) === '') return false
    setCopyRequest((request) => ({ line: index, count: request.count + 1 }))
    return true
  }

  // The handle is rebuilt after every render so its methods always see the
  // current document.
  useEffect(() => {
    if (!apiRef) return
    apiRef.current = { focus: focusStart, insert: insertFromOutside, backspace, goToLine, copyLineValue }
    return () => {
      apiRef.current = null
    }
  })

  return (
    <main className="ledger" ref={ledgerRef} onMouseDown={handleGroundMouseDown}>
      <div className="ledger-column">
        <div className="ledger-scroll" ref={scrollRef}>
          <div className="ledger-canvas" ref={canvasRef}>
            {lines.map((line, index) => (
              <LedgerRow
                key={index}
                index={index}
                line={line}
                value={rowValue(results?.lines[index], {
                  pending: pendingLine === index + 1,
                  sectionTotals: sectionTotals.get(index + 1) ?? NO_TOTALS,
                  locale,
                  sheet: results?.lines,
                })}
                current={!selectionSpansLines && caret.line === index}
                caretCol={showCaret && caret.line === index ? caret.col : null}
                extraCaretCols={showCaret ? extraCarets.get(index) : undefined}
                copySignal={copyRequest.line === index ? copyRequest.count : 0}
                ghost={index === 0 ? ghost : null}
                knownVariables={knownVariables}
                onReorder={handleReorder}
              />
            ))}
            <textarea
              ref={textareaRef}
              className="ledger-input"
              wrap="off"
              aria-label="Sheet content"
              spellCheck={false}
              autoCapitalize="off"
              autoCorrect="off"
              inputMode={inputMode}
              autoFocus
              aria-autocomplete="list"
              aria-controls={completion ? listboxId : undefined}
              aria-activedescendant={completion ? completionOptionId(listboxId, activeIndex) : undefined}
              value={content}
              onChange={handleChange}
              onKeyDown={handleKeyDown}
              onClick={handleClick}
              onMouseDown={handleMouseDown}
              onPaste={handlePaste}
              onSelect={syncSelection}
              onKeyUp={syncSelection}
              onFocus={() => setEditorFocused(true)}
              onBlur={(event) => {
                setEditorFocused(false)
                setTypedAt(null)
                // ABC lasts while the editor has focus. Once focus leaves it
                // (a title typed and left, the sheet list, a dialog) the app
                // keypad is back, so tapping into the sheet shows it again.
                // Judged after the blur has settled: iOS delivers the blur of
                // ABC's own blur-then-focus (and of the Return-after-heading
                // switch just before it) late, when the editor already has
                // focus again, and that blur must not undo the switch.
                const editor = event.currentTarget
                setTimeout(() => {
                  if (document.activeElement === editor) return
                  if (useUiStore.getState().keypadMode === 'system') useUiStore.getState().setKeypadMode('keypad')
                }, 0)
              }}
            />
            {/* After the textarea: painted above it, and next in tab order. */}
            {blank && <EmptyState onInsert={insertFromOutside} />}
            {completion && (
              <Autocomplete
                listboxId={listboxId}
                items={completion.items}
                fragment={completion.fragment}
                activeIndex={activeIndex}
                canvasRef={canvasRef}
                onPick={pickSuggestion}
                onHover={(index) => setActiveSuggestion({ key: completion.key, index })}
              />
            )}
            {scrub && (
              <div
                ref={scrubRef}
                className="ledger-popup ledger-scrub"
                // Just under the scrubbed row; the horizontal position is CSS.
                style={{ top: `calc(var(--row) * ${scrub.lineIdx + 1} + 4px)` }}
                onKeyDown={(event) => {
                  if (event.key !== 'Escape') return
                  event.preventDefault()
                  event.stopPropagation()
                  closeScrub()
                }}
              >
                <div className="ledger-popup-label">SCRUB LINE {scrub.lineIdx + 1}</div>
                <input
                  type="range"
                  min={scrub.value - 100}
                  max={scrub.value + 100}
                  step={1}
                  value={scrub.value}
                  className="ledger-scrub-range"
                  onChange={(event) => handleScrubChange(Number(event.target.value))}
                  aria-label="Scrub number"
                />
                <div className="ledger-scrub-foot">
                  <span className="ledger-scrub-value">{scrub.value}</span>
                  <button type="button" className="ledger-scrub-close" onClick={closeScrub}>
                    CLOSE
                  </button>
                </div>
              </div>
            )}
          </div>
        </div>
        <div className="value-rule" />
      </div>
    </main>
  )
}
