import { tokenizeLine } from '../lib/tokenize'
import type { SyntaxToken } from '../lib/tokenize'

/**
 * Renders one ledger line as coloured tokens (classifier: lib/tokenize.ts).
 *
 * This text sits under a transparent textarea holding the same string, so a
 * token may change COLOUR and TEXT-DECORATION only. Anything that changes a
 * glyph advance (letter-spacing, size, a weight in a proportional face) makes
 * the two layers drift apart. The `.tok-*` rules in index.css keep to that;
 * weight is applied there only under `[data-editor-font="mono"]`.
 */

type SyntaxTokensProps = {
  line: string
  /** Names assigned anywhere in the sheet, coloured as variables where used */
  knownVariables?: ReadonlySet<string>
  /**
   * Set on a line with an error. A string underlines the first token with
   * exactly that text (the undefined name, the unknown unit); `null`
   * underlines every word, because the whole line is at fault.
   */
  errorToken?: string | null
}

const isBlank = (token: SyntaxToken) => token.text.trim() === ''

/** Indexes of the tokens that carry the error underline. */
function errorTokenIndexes(tokens: SyntaxToken[], errorToken: string | null | undefined): Set<number> {
  const marked = new Set<number>()
  if (errorToken === undefined) return marked
  if (errorToken !== null) {
    const hit = tokens.findIndex((token) => token.text === errorToken)
    if (hit !== -1) return marked.add(hit)
  }
  // No single token to blame, or it is not a token of its own: mark them all.
  tokens.forEach((token, i) => {
    if (!isBlank(token)) marked.add(i)
  })
  return marked
}

export function SyntaxTokens({ line, knownVariables, errorToken }: SyntaxTokensProps) {
  const tokens = tokenizeLine(line, knownVariables)
  const marked = errorTokenIndexes(tokens, errorToken)
  // One offending word takes the error colour; a whole-line error keeps the
  // syntax colours and only gains the underline.
  const single = marked.size === 1
  return (
    <>
      {tokens.map((token, i) => {
        const error = marked.has(i) ? (single ? ' tok-error tok-error-word' : ' tok-error') : ''
        return (
          <span key={i} className={`tok-${token.kind}${error}`}>
            {token.text}
          </span>
        )
      })}
    </>
  )
}
