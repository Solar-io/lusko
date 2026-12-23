import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { cleanup, fireEvent, render } from '@testing-library/react'
import { Ledger } from '../../src/components/Ledger'
import { selectAllRange } from '../../src/lib/sheetText'
import { deriveSheetTitle } from '../../src/lib/sheetText'
import { useDocumentStore } from '../../src/state/documentStore'

/**
 * Select All (⌘A / Ctrl+A) covers the rows below the sheet name. The name is
 * the top `# heading` row, so typing or deleting over a select-all must never
 * rename the sheet.
 */

describe('selectAllRange', () => {
  it('starts after the title row and runs to the end', () => {
    expect(selectAllRange('# Budget\n12 + 3\n4 * 5')).toEqual([9, 21])
  })
  it('is empty at the end for a sheet that is only a name', () => {
    expect(selectAllRange('# Budget')).toEqual([8, 8])
  })
  it('is empty at the end of a name followed by a newline only', () => {
    expect(selectAllRange('# Budget\n')).toEqual([9, 9])
  })
  it('does not apply when the top row is not the name', () => {
    expect(selectAllRange('12 + 3\n# Budget')).toBeNull()
    expect(selectAllRange('## Section\n12')).toBeNull()
    expect(selectAllRange('')).toBeNull()
  })
})

describe('Select All in the ledger', () => {
  beforeEach(() => {
    const content = '# Budget\n12 + 3\n4 * 5'
    useDocumentStore.setState({
      sheetId: 'sheet-1',
      sheetName: 'Budget',
      content,
      lines: content.split('\n'),
      selectionStart: 0,
      selectionEnd: 0,
    })
  })
  afterEach(() => cleanup())

  it('selects everything below the name and leaves the name out', () => {
    const { container } = render(<Ledger apiRef={{ current: null }} />)
    const textarea = container.querySelector('textarea') as HTMLTextAreaElement
    textarea.focus()
    const notPrevented = fireEvent.keyDown(textarea, { key: 'a', ctrlKey: true })
    expect(notPrevented).toBe(false) // the editor's own select-all was cancelled
    expect([textarea.selectionStart, textarea.selectionEnd]).toEqual([9, 21])
    expect(textarea.value.slice(textarea.selectionStart, textarea.selectionEnd)).toBe('12 + 3\n4 * 5')
    const state = useDocumentStore.getState()
    expect([state.selectionStart, state.selectionEnd]).toEqual([9, 21])
  })

  it('typing after select-all keeps the name', () => {
    const { container } = render(<Ledger apiRef={{ current: null }} />)
    const textarea = container.querySelector('textarea') as HTMLTextAreaElement
    textarea.focus()
    fireEvent.keyDown(textarea, { key: 'a', metaKey: true })
    // what the browser does when 7 is typed over the selection
    const { selectionStart, selectionEnd } = textarea
    expect([selectionStart, selectionEnd]).toEqual([9, 21])
    const typed = `${textarea.value.slice(0, selectionStart)}7${textarea.value.slice(selectionEnd)}`
    fireEvent.change(textarea, { target: { value: typed } })
    expect(useDocumentStore.getState().content).toBe('# Budget\n7')
    expect(deriveSheetTitle(useDocumentStore.getState().content)).toBe('Budget')
    expect(useDocumentStore.getState().content.startsWith('# Budget\n')).toBe(true)
  })

  it('leaves the editor default alone when the top row is not a name', () => {
    useDocumentStore.setState({ content: '12 + 3', lines: ['12 + 3'] })
    const { container } = render(<Ledger apiRef={{ current: null }} />)
    const textarea = container.querySelector('textarea') as HTMLTextAreaElement
    expect(fireEvent.keyDown(textarea, { key: 'a', ctrlKey: true })).toBe(true)
  })
})
