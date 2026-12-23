import { useMemo } from 'react'
import { exampleRows } from '../lib/examples'
import { sheetVariables } from '../lib/editPipeline'
import { SyntaxTokens } from './SyntaxTokens'

type EmptyStateProps = {
  /** Insert typed text at the caret, through the ledger's input pipeline */
  onInsert: (text: string) => void
}

/**
 * What an empty sheet shows under its ghost title line (N2, N3; NewSheet
 * artboard): a short prompt, examples to drop in with their real results,
 * and a way in for numbers that already live in a file.
 *
 * It sits over the textarea, but only its controls take the pointer: a click
 * anywhere else still lands in the editor.
 */
export function EmptyState({ onInsert }: EmptyStateProps) {
  const locale = typeof navigator === 'undefined' ? undefined : navigator.language
  const rows = useMemo(() => exampleRows(locale), [locale])
  const variables = useMemo(() => new Set(sheetVariables(rows.map((row) => row.display))), [rows])

  return (
    <section className="empty-state" aria-label="Examples">
      <div className="empty-state-intro">
        <h2 className="empty-state-title">Type a line, read the answer on the right</h2>
        <p className="empty-state-lead">Pick an example to drop it into the sheet.</p>
      </div>
      <ul className="example-list">
        {rows.map((row) => (
          <li key={row.display}>
            <button
              type="button"
              className="example-row"
              // Keep the editor focused (and its caret on line 1) through the click.
              onMouseDown={(event) => event.preventDefault()}
              onClick={() => onInsert(row.insert)}
            >
              <span className="example-line">
                <SyntaxTokens line={row.display} knownVariables={variables} />
              </span>
              <span className={row.isNote ? 'example-note' : 'example-result'}>{row.label}</span>
            </button>
          </li>
        ))}
      </ul>
      <p className="empty-state-hint">
        Already have numbers somewhere else? Paste them in.
      </p>
    </section>
  )
}
