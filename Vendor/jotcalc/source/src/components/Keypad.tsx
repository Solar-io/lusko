import { useEffect, useRef } from 'react'
import type { MouseEvent, PointerEvent, ReactNode } from 'react'
import clsx from 'clsx'
import { operatorPrepend } from '../lib/editPipeline'
import { useDocumentStore } from '../state/documentStore'
import { BackspaceIcon, ReturnIcon } from './icons'

type KeypadProps = {
  /** Type at the caret through the ledger's pipeline (LedgerApi.insert) */
  onInsert: (text: string) => void
  /** Delete before the caret through the same pipeline (LedgerApi.backspace) */
  onBackspace: () => void
  /** ABC: hand over to the system keyboard */
  onSystemKeyboard: () => void
}

type Key = {
  /** What the key shows */
  face: ReactNode
  /** What it types, in ASCII: the pipeline makes the display glyphs (`*` becomes ` × `) */
  input?: string
  label?: string
  kind: 'num' | 'op' | 'enter' | 'abc' | 'delete'
  /** Grid placement for the two wide keys */
  className?: string
}

/**
 * Five columns, exactly as the MobileEditor artboard lays them out: enter
 * spans two rows, 0 spans two columns.
 */
const KEYS: Key[] = [
  { face: 'ABC', label: 'Switch to text keyboard', kind: 'abc' },
  { face: '(', input: '(', kind: 'op' },
  { face: ')', input: ')', kind: 'op' },
  { face: '%', input: '%', kind: 'op' },
  { face: <BackspaceIcon />, label: 'Delete', kind: 'delete' },

  { face: '7', input: '7', kind: 'num' },
  { face: '8', input: '8', kind: 'num' },
  { face: '9', input: '9', kind: 'num' },
  { face: '÷', input: '/', label: 'Divide', kind: 'op' },
  { face: '$', input: '$', kind: 'op' },

  { face: '4', input: '4', kind: 'num' },
  { face: '5', input: '5', kind: 'num' },
  { face: '6', input: '6', kind: 'num' },
  { face: '×', input: '*', label: 'Multiply', kind: 'op' },
  { face: '=', input: '=', kind: 'op' },

  { face: '1', input: '1', kind: 'num' },
  { face: '2', input: '2', kind: 'num' },
  { face: '3', input: '3', kind: 'num' },
  { face: '−', input: '-', label: 'Subtract', kind: 'op' },
  { face: <ReturnIcon />, input: '\n', label: 'New line', kind: 'enter', className: 'key-tall' },

  { face: '0', input: '0', kind: 'num', className: 'key-wide' },
  { face: '.', input: '.', kind: 'num' },
  { face: '+', input: '+', label: 'Add', kind: 'op' },
]

/** Held delete: repeats after this long, then at this rate, like a keyboard's. */
const REPEAT_DELAY_MS = 450
const REPEAT_EVERY_MS = 70

/**
 * The phone keypad (M5). Every key types through the ledger's one input
 * pipeline, so a keypad `×` becomes ` × ` exactly as a typed `*` does, and an
 * operator on an empty line continues from the line above (`line3 + `), as
 * typing it does (build plan 1.7).
 *
 * A press never takes focus from the editor: the textarea keeps its caret and
 * selection, and with `inputMode="none"` no system keyboard comes up.
 */
export function Keypad({ onInsert, onBackspace, onSystemKeyboard }: KeypadProps) {
  const repeat = useRef<{ timer?: number; interval?: number; fired: boolean }>({ fired: false })

  const stopRepeat = () => {
    window.clearTimeout(repeat.current.timer)
    window.clearInterval(repeat.current.interval)
    repeat.current.timer = undefined
    repeat.current.interval = undefined
  }
  useEffect(() => {
    const held = repeat.current
    return () => {
      window.clearTimeout(held.timer)
      window.clearInterval(held.interval)
    }
  }, [])

  const type = (input: string) => {
    const { content, selectionStart, selectionEnd, results } = useDocumentStore.getState()
    const prepend =
      selectionStart === selectionEnd
        ? operatorPrepend(content, selectionStart, { key: input }, results?.lines)
        : null
    onInsert(prepend ?? input)
  }

  const onKeyPointerDown = (key: Key) => (event: PointerEvent<HTMLButtonElement>) => {
    event.preventDefault()
    if (key.kind !== 'delete') return
    stopRepeat()
    repeat.current.fired = false
    repeat.current.timer = window.setTimeout(() => {
      repeat.current.fired = true
      onBackspace()
      repeat.current.interval = window.setInterval(onBackspace, REPEAT_EVERY_MS)
    }, REPEAT_DELAY_MS)
  }

  const onKeyClick = (key: Key) => {
    if (key.kind === 'delete') {
      stopRepeat()
      // A held delete has already deleted; the click that ends it must not.
      if (repeat.current.fired) repeat.current.fired = false
      else onBackspace()
      return
    }
    if (key.kind === 'abc') onSystemKeyboard()
    else if (key.input !== undefined) type(key.input)
  }

  return (
    <div className="keypad" role="group" aria-label="Keypad">
      {KEYS.map((key, index) => (
        <button
          key={index}
          type="button"
          className={clsx('key', `key-${key.kind}`, key.className)}
          aria-label={key.label}
          onPointerDown={onKeyPointerDown(key)}
          onPointerUp={key.kind === 'delete' ? stopRepeat : undefined}
          onPointerCancel={key.kind === 'delete' ? stopRepeat : undefined}
          onPointerLeave={key.kind === 'delete' ? stopRepeat : undefined}
          onMouseDown={(event: MouseEvent) => event.preventDefault()}
          onContextMenu={(event) => event.preventDefault()}
          onClick={() => onKeyClick(key)}
        >
          {key.face}
        </button>
      ))}
    </div>
  )
}
