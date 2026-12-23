import { useMemo } from 'react'
import { isPendingLine } from '../lib/errorWording'
import { caretPosition } from '../lib/sheetText'
import { deriveSummary } from '../lib/summary'
import type { SheetSummary } from '../lib/summary'
import { useDocumentStore } from '../state/documentStore'

/**
 * The open sheet's summary (lib/summary `deriveSummary`) and the line that is
 * still being typed, for the ledger's section rows and the summary panel.
 *
 * Only the caret line of a focused editor can be pending, so the line being
 * typed never shows up as an issue, an error or a skipped line. The
 * summary is memoised on the engine results and that line, not on keystrokes
 * that change neither.
 */
export function useSheetSummary(): { summary: SheetSummary | null; pendingLine: number | null } {
  const content = useDocumentStore((state) => state.content)
  const results = useDocumentStore((state) => state.results)
  const selectionStart = useDocumentStore((state) => state.selectionStart)
  const selectionEnd = useDocumentStore((state) => state.selectionEnd)
  const editorFocused = useDocumentStore((state) => state.editorFocused)

  const caret = caretPosition(content, selectionStart)
  // A selection that spans lines is not typing on one line
  const pendingLine = isPendingLine({
    error: results?.lines[caret.line]?.error,
    isCaretLine: caretPosition(content, selectionEnd).line === caret.line,
    editorFocused,
  })
    ? caret.line + 1
    : null

  const summary = useMemo(() => (results ? deriveSummary(results.lines, pendingLine) : null), [results, pendingLine])
  return { summary, pendingLine }
}
