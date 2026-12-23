import { evaluateDocument } from '../modules/engine/evaluate'
import { normalizeInput } from './normalizeInput'
import { copyTextForRow, rowValue } from './rowValue'

/**
 * The example list on an empty sheet (N2, NewSheet artboard).
 *
 * Each example is written the way a person would type it (`*`, not `×`), so a
 * click sends it through the same input pipeline as typing and the sheet gets
 * exactly what typing would have produced. `line` is the one line the list
 * shows; `insert` is what lands in the sheet, which for `rent × 12` includes
 * the line that defines `rent`, so the inserted line shows the same answer the
 * list promised instead of "rent is not defined".
 */
export type Example = {
  /** The line shown in the list, as typed */
  line: string
  /** What a click inserts, as typed (defaults to `line`) */
  insert?: string
  /** Shown instead of a result, for lines that have none (a section heading) */
  note?: string
}

export const EXAMPLES: readonly Example[] = [
  { line: '48 in to cm' },
  { line: 'today + 200d' },
  { line: 'days until 12/25/2026' },
  { line: 'rent = $2150' },
  { line: 'rent*12', insert: 'rent = $2150\nrent*12' },
  { line: '## Housing', note: 'starts a section with its own subtotal' },
]

export type ExampleRow = {
  /** The line as it will appear in the sheet (after auto-expand) */
  display: string
  /** Typed text to insert */
  insert: string
  /** Right-hand label: the computed result, or the example's note */
  label: string
  /** The label is prose (a note), not a value */
  isNote: boolean
}

/**
 * The rows of the example list. Results are computed, not written down: the
 * examples are evaluated together as one document (so `rent × 12` sees
 * `rent`), and each label is exactly what the sheet will show for that line.
 */
export function exampleRows(locale?: string, examples: readonly Example[] = EXAMPLES): ExampleRow[] {
  const lines = examples.map((example) => normalizeInput(example.line))
  const results = evaluateDocument(lines, locale).lines
  return examples.map((example, index) => {
    const computed = copyTextForRow(rowValue(results[index], { locale }))
    return {
      display: lines[index],
      insert: example.insert ?? example.line,
      label: example.note ?? computed,
      isNote: example.note !== undefined,
    }
  })
}
