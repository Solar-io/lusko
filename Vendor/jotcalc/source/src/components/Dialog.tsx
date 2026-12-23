import { useLayoutEffect, useRef } from 'react'
import type { KeyboardEvent, MouseEvent, ReactNode, RefObject, SyntheticEvent } from 'react'
import clsx from 'clsx'

const FOCUSABLE = 'button, [href], input, select, textarea, [tabindex]:not([tabindex="-1"])'

/** The controls Tab can reach inside `root`, in order: enabled and rendered. */
function focusableIn(root: HTMLElement): HTMLElement[] {
  return Array.from(root.querySelectorAll<HTMLElement>(FOCUSABLE)).filter(
    (element) =>
      !element.matches(':disabled') && element.tabIndex >= 0 && element.getClientRects().length > 0,
  )
}

type TextSelection = { start: number; end: number; direction: 'forward' | 'backward' | 'none' }

/** The selection of a text field, or null for anything else. */
function readSelection(element: HTMLElement | null): TextSelection | null {
  if (!(element instanceof HTMLTextAreaElement || element instanceof HTMLInputElement)) return null
  try {
    const { selectionStart, selectionEnd, selectionDirection } = element
    if (selectionStart === null || selectionEnd === null) return null
    return { start: selectionStart, end: selectionEnd, direction: selectionDirection ?? 'none' }
  } catch {
    // Inputs without a text selection (checkbox, ...) throw.
    return null
  }
}

type DialogProps = {
  /** Accessible name */
  label: string
  /** Esc, or a press on the scrim. The parent closes the dialog by unmounting it. */
  onClose: () => void
  className?: string
  /** Focused when the dialog opens. Default: the dialog itself, so Tab starts at its first control. */
  initialFocusRef?: RefObject<HTMLElement | null>
  /** Where focus goes when it closes. Default: whatever had focus before it opened. */
  returnFocus?: () => HTMLElement | null
  children: ReactNode
}

/**
 * A modal dialog on the native `<dialog>` element (build plan 1.9), mounted
 * only while it is open.
 *
 * `showModal()` brings the inert page behind and Esc. This component adds what
 * the element leaves to the page:
 * - Tab and Shift+Tab wrap inside the dialog instead of leaving for the
 *   browser's toolbar.
 * - The open state lives in the store, not in the element: Esc (the `cancel`
 *   event) and a press on the scrim call `onClose`, and if the browser closes
 *   the element by itself, `onClose` still runs so the two never disagree.
 * - On close, focus goes back where it came from, or where `returnFocus` says;
 *   a text field gets its caret and selection back too.
 * - The scrim is `::backdrop`, painted per theme in index.css.
 */
export function Dialog({ label, onClose, className, initialFocusRef, returnFocus, children }: DialogProps) {
  const dialogRef = useRef<HTMLDialogElement>(null)
  // The latest callbacks, for the listeners and the unmount cleanup.
  const onCloseRef = useRef(onClose)
  const returnFocusRef = useRef(returnFocus)
  /** Set while this component closes the element itself, so that `close` event is not a request */
  const closingRef = useRef(false)
  /** A press that began on the scrim: only a press that also ends there closes */
  const pressOnScrimRef = useRef(false)

  useLayoutEffect(() => {
    onCloseRef.current = onClose
    returnFocusRef.current = returnFocus
  })

  useLayoutEffect(() => {
    const dialog = dialogRef.current
    if (!dialog) return
    const previous = document.activeElement instanceof HTMLElement ? document.activeElement : null
    closingRef.current = false
    if (!dialog.open) {
      // jsdom 25 has no showModal; an open attribute is enough there.
      if (typeof dialog.showModal === 'function') dialog.showModal()
      else dialog.setAttribute('open', '')
    }
    ;(initialFocusRef?.current ?? dialog).focus()

    return () => {
      closingRef.current = true
      const target = returnFocusRef.current ? returnFocusRef.current() : previous
      // Read a text field's selection before closing: Chrome's own focus
      // restore on close can put the caret back at the start of a field that
      // had focus before showModal (seen after typing in the palette), and
      // the editor must not lose its place.
      const selection = readSelection(target)
      // Close before moving focus: while the dialog is modal, the page behind
      // is inert and cannot take it.
      if (dialog.open) {
        if (typeof dialog.close === 'function') dialog.close()
        else dialog.removeAttribute('open')
      }
      if (!target?.isConnected) return
      target.focus({ preventScroll: true })
      if (selection && (target instanceof HTMLTextAreaElement || target instanceof HTMLInputElement)) {
        target.setSelectionRange(selection.start, selection.end, selection.direction)
      }
    }
  }, [initialFocusRef])

  const onCancel = (event: SyntheticEvent<HTMLDialogElement>) => {
    // Esc. The store decides; the element closes when the parent unmounts it.
    event.preventDefault()
    onCloseRef.current()
  }

  // The browser may still close the element itself (a repeated Esc it will not
  // let the page cancel). Keep the store in step.
  const onNativeClose = () => {
    if (!closingRef.current) onCloseRef.current()
  }

  // A modal <dialog> keeps focus off the page behind, but Tab past its last
  // control still leaves for the browser's own toolbar. Wrap instead, both
  // ways, so the keyboard stays with the dialog until it is closed.
  const onKeyDown = (event: KeyboardEvent<HTMLDialogElement>) => {
    if (event.key !== 'Tab') return
    const items = focusableIn(event.currentTarget)
    const current = document.activeElement
    if (items.length === 0) {
      event.preventDefault()
      return
    }
    const first = items[0]
    const last = items[items.length - 1]
    if (event.shiftKey && (current === first || current === event.currentTarget)) {
      event.preventDefault()
      last.focus()
    } else if (!event.shiftKey && current === last) {
      event.preventDefault()
      first.focus()
    }
  }

  /** A click on the dialog element itself, outside its box, is a click on the scrim. */
  const onScrim = (event: MouseEvent<HTMLDialogElement>) => {
    const dialog = event.currentTarget
    if (event.target !== dialog) return false
    const box = dialog.getBoundingClientRect()
    return (
      event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom
    )
  }

  return (
    <dialog
      ref={dialogRef}
      aria-label={label}
      className={clsx('app-dialog', className)}
      tabIndex={-1}
      onCancel={onCancel}
      onClose={onNativeClose}
      onKeyDown={onKeyDown}
      onMouseDown={(event) => {
        pressOnScrimRef.current = onScrim(event)
      }}
      onClick={(event) => {
        if (pressOnScrimRef.current && onScrim(event)) onCloseRef.current()
        pressOnScrimRef.current = false
      }}
    >
      {children}
    </dialog>
  )
}
