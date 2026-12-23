import { afterEach, describe, expect, it } from 'vitest'
import { cleanup, fireEvent, render } from '@testing-library/react'
import { Ledger } from '../../src/components/Ledger'
import { useDocumentStore } from '../../src/state/documentStore'

/**
 * The browser's key path through the real ledger: a click or arrow places the
 * caret (`select` event, store updated), the key makes the textarea change its
 * own value, and the `change` event carries the result.
 */
function open(content: string, start: number, end = start) {
  useDocumentStore.setState({
    sheetId: 'sheet-1',
    sheetName: 'Untitled',
    content,
    lines: content.split('\n'),
    selectionStart: start,
    selectionEnd: end,
  })
  const { container } = render(<Ledger apiRef={{ current: null }} />)
  const textarea = container.querySelector('textarea') as HTMLTextAreaElement
  textarea.focus()
  textarea.setSelectionRange(start, end)
  fireEvent.select(textarea)
  return textarea
}

/** What the browser does for a key that removes text: new value, caret, `change` */
function browserEdit(textarea: HTMLTextAreaElement, value: string, caret: number) {
  const setValue = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value')?.set
  setValue?.call(textarea, value)
  textarea.setSelectionRange(caret, caret)
  fireEvent.input(textarea)
}

afterEach(() => cleanup())

describe('group commas on the real key path', () => {
  it('Delete between 1 and the comma in `n = 1,567` removes the comma only', () => {
    const textarea = open('n = 1,567', 5)
    textarea.setSelectionRange(5, 5)
    fireEvent.keyDown(textarea, { key: 'Delete' })
    browserEdit(textarea, 'n = 1567', 5)
    expect(useDocumentStore.getState().content).toBe('n = 1567')
  })

  it('Backspace right after the comma removes the comma only', () => {
    const textarea = open('n = 1,567', 6)
    fireEvent.keyDown(textarea, { key: 'Backspace' })
    browserEdit(textarea, 'n = 1567', 5)
    expect(useDocumentStore.getState().content).toBe('n = 1567')
  })

  it('cutting the 5 inside `1,567` leaves `n = 167`', () => {
    const textarea = open('n = 1,567', 6, 7)
    fireEvent.keyDown(textarea, { key: 'x', metaKey: true })
    browserEdit(textarea, 'n = 1,67', 6)
    expect(useDocumentStore.getState().content).toBe('n = 167')
  })
})
