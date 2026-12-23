import type { DragEvent } from 'react'
import clsx from 'clsx'
import type { RowValue } from '../lib/rowValue'
import { SyntaxTokens } from './SyntaxTokens'
import { ValueCell } from './ValueCell'

/**
 * One ledger line: gutter number / expression / value.
 *
 * All geometry (track widths, row height, text inset) comes from the --lg-*
 * and --row variables on `.ledger` in index.css. Nothing here repeats a
 * number, so a media query can re-lay the row out without touching this file.
 *
 * Gutter numbers are draggable for line reorder. The sticky gutter cell paints
 * above the transparent textarea overlay (z-index 1 vs auto), so drags land on
 * the number while typing keeps going to the overlay.
 */

export type LedgerRowProps = {
  index: number
  line: string
  /** What the value column shows for this line (lib/rowValue.ts) */
  value: RowValue
  /** True for the row containing the caret (derived, never stored) */
  current: boolean
  /** Caret column on this row while the caret is showing; null = no caret */
  caretCol: number | null
  /** Columns of the other cursors on this row while several exist (Option/Alt-drag) */
  extraCaretCols?: readonly number[]
  /** Ghost text shown on line 1 of an empty sheet */
  ghost: string | null
  knownVariables: ReadonlySet<string>
  /** Changes each time this row's value should be copied as if clicked (⌘⇧C); 0 = never */
  copySignal?: number
  onReorder: (from: number, to: number) => void
}

export function LedgerRow({
  index,
  line,
  value,
  current,
  caretCol,
  extraCaretCols,
  ghost,
  knownVariables,
  copySignal = 0,
  onReorder,
}: LedgerRowProps) {
  const handleDragStart = (event: DragEvent<HTMLDivElement>) => {
    event.dataTransfer.setData('text/plain', String(index))
    event.dataTransfer.effectAllowed = 'move'
  }
  const handleDragOver = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault()
    event.dataTransfer.dropEffect = 'move'
  }
  const handleDrop = (event: DragEvent<HTMLDivElement>) => {
    event.preventDefault()
    const from = Number(event.dataTransfer.getData('text/plain'))
    onReorder(from, index)
  }

  const error = value.kind === 'error'

  return (
    // Current-row tint, marker and line-number colours: `.ledger-row.current`
    // and `.ledger-row.error` in index.css.
    <div className={clsx('ledger-row', current && 'current', error && 'error')}>
      <div className="row-number" onDragOver={handleDragOver} onDrop={handleDrop}>
        <div className="row-number-handle" draggable onDragStart={handleDragStart} title="Drag to reorder line">
          {index + 1}
        </div>
      </div>
      <div className="row-expression">
        {ghost !== null ? (
          <span className="row-ghost">{ghost}</span>
        ) : (
          <SyntaxTokens
            line={line === '' ? ' ' : line}
            knownVariables={knownVariables}
            errorToken={error ? value.token : undefined}
          />
        )}
        {caretCol !== null && (
          // Caret mirror: the text before the caret, invisible, in the row's
          // own font at weight 400 (exactly what the textarea draws), with the
          // caret as the next inline box. The browser's text layout puts it
          // where the native caret is, in any typeface and at any size. Keyed
          // on the column so the blink restarts solid after every move.
          <span className="caret-track" aria-hidden key={caretCol}>
            {line.slice(0, caretCol)}
            <span className="ledger-caret" />
          </span>
        )}
        {extraCaretCols?.map((col) => (
          <span className="caret-track" aria-hidden key={col}>
            {line.slice(0, col)}
            <span className="ledger-caret" />
          </span>
        ))}
      </div>
      <ValueCell value={value} copySignal={copySignal} />
    </div>
  )
}
