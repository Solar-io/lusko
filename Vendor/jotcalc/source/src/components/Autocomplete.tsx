import { useLayoutEffect, useRef } from 'react'
import type { RefObject } from 'react'
import clsx from 'clsx'
import { completionOptionId as optionId } from '../lib/completion'
import type { CompletionItem } from '../lib/completion'

/**
 * The autocomplete popup (A1, A2; Focus artboard): what the identifier being
 * typed could be, variables first with their current values, then functions.
 *
 * Focus never leaves the textarea (build plan 1.9): the ledger owns the keys
 * (Tab inserts, ↑↓ move, Esc dismisses) and points the textarea's
 * `aria-activedescendant` at the highlighted option here. A press on an
 * option inserts it without taking focus.
 *
 * It opens under the caret's row with the option text starting at the caret,
 * as drawn, and flips above the row when there is no room below.
 */

/** Border 1 + list padding 6 + option padding 8: the option text sits this far in from the popup edge. */
const TEXT_INSET = 15
const GAP = 4

type AutocompleteProps = {
  listboxId: string
  items: readonly CompletionItem[]
  /** What was typed: its length is the highlighted prefix of every option */
  fragment: string
  activeIndex: number
  /** The ledger canvas: the popup's positioning box and where the caret is found */
  canvasRef: RefObject<HTMLDivElement | null>
  onPick: (index: number) => void
  onHover: (index: number) => void
}

export function Autocomplete({ listboxId, items, fragment, activeIndex, canvasRef, onPick, onHover }: AutocompleteProps) {
  const popupRef = useRef<HTMLDivElement>(null)
  const listRef = useRef<HTMLDivElement>(null)

  // Under the caret, after every render: the caret moves with each keystroke.
  useLayoutEffect(() => {
    const popup = popupRef.current
    const canvas = canvasRef.current
    const caret = canvas?.querySelector('.ledger-caret')
    if (!popup || !canvas || !caret) return
    const row = caret.closest('.ledger-row') ?? caret
    const origin = canvas.getBoundingClientRect()
    const caretBox = caret.getBoundingClientRect()
    const rowBox = row.getBoundingClientRect()

    // The caret is centred on the insertion point.
    let left = caretBox.left + caretBox.width / 2 - origin.left - TEXT_INSET
    let top = rowBox.bottom - origin.top + GAP

    // Stay inside the visible part of the scroller.
    const port = canvas.parentElement
    if (port) {
      const viewRight = port.scrollLeft + port.clientWidth
      left = Math.max(port.scrollLeft + GAP, Math.min(left, viewRight - popup.offsetWidth - GAP))
      const viewBottom = port.scrollTop + port.clientHeight
      const above = rowBox.top - origin.top - GAP - popup.offsetHeight
      if (top + popup.offsetHeight > viewBottom && above >= port.scrollTop) top = above
    }
    popup.style.left = `${Math.round(left)}px`
    popup.style.top = `${Math.round(top)}px`
  })

  // Keep the highlighted option in view inside the list (never scrolls the ledger).
  useLayoutEffect(() => {
    const list = listRef.current
    const option = list?.querySelector<HTMLElement>('[aria-selected="true"]')
    if (!list || !option) return
    if (option.offsetTop < list.scrollTop) list.scrollTop = option.offsetTop
    else if (option.offsetTop + option.offsetHeight > list.scrollTop + list.clientHeight) {
      list.scrollTop = option.offsetTop + option.offsetHeight - list.clientHeight
    }
  }, [activeIndex, items])

  const variables = items.filter((item) => item.kind === 'variable')
  const functions = items.filter((item) => item.kind === 'function')

  const renderOption = (item: CompletionItem, index: number) => (
    <div
      key={`${item.kind}:${item.name}`}
      id={optionId(listboxId, index)}
      role="option"
      aria-selected={index === activeIndex}
      className={clsx('autocomplete-option', index === activeIndex && 'active')}
      // Keep the textarea focused through the press.
      onMouseDown={(event) => event.preventDefault()}
      onClick={() => onPick(index)}
      onPointerMove={() => {
        if (index !== activeIndex) onHover(index)
      }}
    >
      <span className="autocomplete-name">
        <span className="autocomplete-match">{item.label.slice(0, fragment.length)}</span>
        {item.label.slice(fragment.length)}
      </span>
      {item.detail !== null && (
        <span className={clsx('autocomplete-detail', item.kind === 'function' && 'prose')}>{item.detail}</span>
      )}
    </div>
  )

  return (
    <div ref={popupRef} className="autocomplete">
      <div ref={listRef} id={listboxId} role="listbox" aria-label="Suggestions" className="autocomplete-list">
        {variables.length > 0 && (
          <div role="group" aria-label="Variables">
            <div className="autocomplete-label" aria-hidden>
              Variables
            </div>
            {variables.map((item) => renderOption(item, items.indexOf(item)))}
          </div>
        )}
        {functions.length > 0 && (
          <div role="group" aria-label="Functions">
            <div className="autocomplete-label" aria-hidden>
              Functions
            </div>
            {functions.map((item) => renderOption(item, items.indexOf(item)))}
          </div>
        )}
      </div>
      <div className="autocomplete-foot" aria-hidden>
        <span>tab insert</span>
        <span>↑↓ move</span>
        <span>esc dismiss</span>
      </div>
    </div>
  )
}
