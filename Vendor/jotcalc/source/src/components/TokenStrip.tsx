import { useMemo } from 'react'
import type { PointerEvent, MouseEvent } from 'react'
import clsx from 'clsx'
import { chipInsertion, stripTokens } from '../lib/tokenStrip'
import { useDocumentStore } from '../state/documentStore'

type TokenStripProps = {
  /** Insert at the caret through the ledger's pipeline (LedgerApi.insert) */
  onInsert: (text: string) => void
  /** The system keyboard is in use: lead with a way back to the keypad */
  systemKeyboard: boolean
  onShowKeypad: () => void
}

/**
 * Keep the editor's focus (and the phone keyboard, whichever is up) through a
 * press: the insert lands at the caret instead of blurring the field first.
 */
const keepFocus = (event: PointerEvent | MouseEvent) => event.preventDefault()

/**
 * The phone token strip (M4; MobileEditor artboard, above the keypad): the
 * sheet's variables in document order, then the units its results are in.
 * A tap types the token at the caret, through the same pipeline as a key.
 * It scrolls sideways when the sheet has more names than fit.
 *
 * With the system keyboard up (ABC), the keypad is gone and the strip leads
 * with `123` to bring it back (build plan 1.7; not drawn on the artboard).
 */
export function TokenStrip({ onInsert, systemKeyboard, onShowKeypad }: TokenStripProps) {
  const lines = useDocumentStore((state) => state.lines)
  const results = useDocumentStore((state) => state.results)
  const tokens = useMemo(() => stripTokens(lines, results?.lines), [lines, results])

  const insert = (token: string) => {
    const { content, selectionStart } = useDocumentStore.getState()
    onInsert(chipInsertion(content.slice(0, selectionStart), token))
  }

  return (
    <div className="token-strip" role="toolbar" aria-label="Insert a name or unit">
      {systemKeyboard && (
        <button
          type="button"
          className="token-chip keypad-switch"
          aria-label="Switch to keypad"
          onPointerDown={keepFocus}
          onMouseDown={keepFocus}
          onClick={onShowKeypad}
        >
          123
        </button>
      )}
      {tokens.map((token) => (
        <button
          key={`${token.kind}:${token.text}`}
          type="button"
          className={clsx('token-chip', token.kind)}
          onPointerDown={keepFocus}
          onMouseDown={keepFocus}
          onClick={() => insert(token.text)}
        >
          {token.text}
        </button>
      ))}
      {tokens.length === 0 && <span className="token-strip-hint">Values you name appear here</span>}
    </div>
  )
}
