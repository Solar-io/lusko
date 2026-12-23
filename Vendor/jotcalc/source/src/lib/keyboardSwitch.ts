import { flushSync } from 'react-dom'
import { useUiStore } from '../state/uiStore'
import type { KeypadMode } from '../state/uiStore'

/**
 * The editor's text field, for focus to come back to without moving its caret
 * (LedgerApi.focus puts the caret on line 1, which is right after opening a
 * sheet and wrong after a look at the palette).
 */
export const editorElement = () => document.querySelector<HTMLElement>('textarea.ledger-input')

/**
 * Keypad or system keyboard (build plan 1.7). A new `inputMode` takes effect
 * when the field gains focus, so the editor is re-focused inside the same tap:
 * that is what lets iOS and Android bring their keyboard up (or put it away)
 * now. The system keyboard is for as long as the editor keeps focus (leaving
 * it brings the keypad back). The textarea keeps its caret and selection through the blur.
 */
export function switchKeyboard(mode: KeypadMode) {
  const editor = editorElement()
  // Blur first: leaving the editor puts the keypad back (Ledger's onBlur), so
  // the mode chosen here must be set after it, not before.
  // Hand focus to a throwaway text input first: iOS does not raise its keyboard
  // when the same field is blurred and refocused in one tap with `inputMode`
  // flipping from none to text (the field is still the "keyboardless" session).
  const relay = mode === 'system' ? document.createElement('input') : null
  if (relay) {
    relay.setAttribute('aria-hidden', 'true')
    relay.tabIndex = -1
    relay.style.cssText = 'position:fixed;top:0;left:0;width:1px;height:1px;opacity:0;font-size:16px;border:0;padding:0'
    document.body.appendChild(relay)
    relay.focus({ preventScroll: true })
  }
  editor?.blur()
  flushSync(() => useUiStore.getState().setKeypadMode(mode))
  if (!editor) {
    relay?.remove()
    return
  }
  editor.focus({ preventScroll: true })
  relay?.remove()
}

