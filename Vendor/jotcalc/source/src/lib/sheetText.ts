/**
 * Small pure readers over a sheet's text: where the caret is, and what the
 * sheet is called. No React, no stores.
 */

/** (line, col) of a caret offset, both 0-based. Past-the-end offsets clamp to the last line's end. */
export function caretPosition(content: string, selectionStart: number): { line: number; col: number } {
  const lines = content.split('\n')
  let charCount = 0
  for (let lineIdx = 0; lineIdx < lines.length; lineIdx += 1) {
    const lineLength = lines[lineIdx].length
    if (charCount + lineLength >= selectionStart) {
      return { line: lineIdx, col: selectionStart - charCount }
    }
    charCount += lineLength + 1 // +1 for the newline
  }
  return { line: lines.length - 1, col: lines[lines.length - 1]?.length ?? 0 }
}

/** Sheet name = first `# heading` line; `##`/`###` are sections, not names. */
export function deriveSheetTitle(content: string): string | null {
  const maybeTitle = content
    .split('\n')
    .map((line) => line.trim())
    .find((line) => line.startsWith('#') && !line.startsWith('##'))
  if (!maybeTitle) return null
  const title = maybeTitle.replace(/^#\s*/, '').trim()
  return title || null
}

export const UNTITLED = 'Untitled'

/**
 * What Select All covers: everything below the sheet name, as `[start, end)`.
 * The name is the top `# heading` row, and typing or deleting over a select-all
 * must not rename the sheet. Null when the top row is not the name (no `#` line
 * first), so the editor's own select-all applies. A sheet that is only the name
 * gives an empty range at its end.
 */
export function selectAllRange(content: string): [number, number] | null {
  const firstBreak = content.indexOf('\n')
  const top = (firstBreak === -1 ? content : content.slice(0, firstBreak)).trim()
  if (!top.startsWith('#') || top.startsWith('##')) return null
  if (firstBreak === -1) return [content.length, content.length]
  return [firstBreak + 1, content.length]
}

/**
 * The name a sheet carries for its current text. A sheet without a `#` line is
 * `Untitled`, so removing the title line un-names the sheet and the header and
 * the sheet list always agree.
 */
export function sheetNameFor(content: string): string {
  return deriveSheetTitle(content) ?? UNTITLED
}
