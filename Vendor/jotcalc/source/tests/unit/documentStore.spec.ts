import { describe, it, expect, beforeEach } from 'vitest'
import { useDocumentStore } from '../../src/state/documentStore'

describe('useDocumentStore', () => {
  beforeEach(() => {
    // Reset store to initial state
    useDocumentStore.setState({
      sheetId: 'default',
      sheetName: 'Untitled',
      content: '',
      lines: [''],
      results: null,
      isCalculating: false,
      selectionStart: 0,
    })
  })

  it('initializes with default values', () => {
    const state = useDocumentStore.getState()
    expect(state.sheetId).toBe('default')
    expect(state.sheetName).toBe('Untitled')
    expect(state.content).toBe('')
    expect(state.lines).toEqual([''])
    expect(state.selectionStart).toBe(0)
    expect(state.isCalculating).toBe(false)
  })

  it('sets content and updates lines', () => {
    const { setContent } = useDocumentStore.getState()
    const testContent = 'line 1\nline 2\nline 3'

    setContent(testContent)

    const state = useDocumentStore.getState()
    expect(state.content).toBe(testContent)
    expect(state.lines).toEqual(['line 1', 'line 2', 'line 3'])
  })

  it('inserts text at selection', () => {
    const { setContent, setSelection, insertTextAtSelection } = useDocumentStore.getState()

    setContent('hello world')
    setSelection(5) // After "hello"
    insertTextAtSelection(' there')

    const state = useDocumentStore.getState()
    expect(state.content).toBe('hello there world')
    expect(state.selectionStart).toBe(11) // After "hello there"
    expect(state.lines).toEqual(['hello there world'])
  })

  it('inserts text at start', () => {
    const { setContent, setSelection, insertTextAtSelection } = useDocumentStore.getState()

    setContent('world')
    setSelection(0)
    insertTextAtSelection('hello ')

    const state = useDocumentStore.getState()
    expect(state.content).toBe('hello world')
    expect(state.selectionStart).toBe(6)
  })

  it('inserts text at end', () => {
    const { setContent, insertTextAtSelection } = useDocumentStore.getState()

    setContent('hello')
    useDocumentStore.setState({ selectionStart: 5 })
    insertTextAtSelection(' world')

    const state = useDocumentStore.getState()
    expect(state.content).toBe('hello world')
    expect(state.selectionStart).toBe(11)
  })

  it('deletes character at selection', () => {
    const { setContent, setSelection, deleteCharAtSelection } = useDocumentStore.getState()

    setContent('hello')
    setSelection(5) // After "hello"
    deleteCharAtSelection()

    const state = useDocumentStore.getState()
    expect(state.content).toBe('hell')
    expect(state.selectionStart).toBe(4)
  })

  it('handles deletion at start of document', () => {
    const { setContent, setSelection, deleteCharAtSelection } = useDocumentStore.getState()

    setContent('hello')
    setSelection(0)
    deleteCharAtSelection()

    const state = useDocumentStore.getState()
    expect(state.content).toBe('hello') // No change
    expect(state.selectionStart).toBe(0)
  })

  it('sets sheet data correctly', () => {
    const { setSheet } = useDocumentStore.getState()

    setSheet('sheet-123', 'My Sheet', 'a = 10\nb = 20')

    const state = useDocumentStore.getState()
    expect(state.sheetId).toBe('sheet-123')
    expect(state.sheetName).toBe('My Sheet')
    expect(state.content).toBe('a = 10\nb = 20')
    expect(state.lines).toEqual(['a = 10', 'b = 20'])
  })

  it('updates sheet name', () => {
    const { setSheetName } = useDocumentStore.getState()

    setSheetName('Updated Name')

    const state = useDocumentStore.getState()
    expect(state.sheetName).toBe('Updated Name')
  })

  it('updates selection', () => {
    const { setSelection } = useDocumentStore.getState()

    setSelection(42)

    const state = useDocumentStore.getState()
    expect(state.selectionStart).toBe(42)
  })

  it('handles multiline content correctly', () => {
    const { setContent, setSelection, insertTextAtSelection } = useDocumentStore.getState()

    setContent('line 1\nline 2')
    setSelection(6) // After "line 1"
    insertTextAtSelection(' updated')

    const state = useDocumentStore.getState()
    expect(state.content).toBe('line 1 updated\nline 2')
    expect(state.lines).toEqual(['line 1 updated', 'line 2'])
  })

  it('setSelection(start) collapses the selection; setSelection(start, end) keeps a range', () => {
    const { setSelection } = useDocumentStore.getState()

    setSelection(3, 9)
    expect(useDocumentStore.getState().selectionStart).toBe(3)
    expect(useDocumentStore.getState().selectionEnd).toBe(9)

    setSelection(4)
    expect(useDocumentStore.getState().selectionStart).toBe(4)
    expect(useDocumentStore.getState().selectionEnd).toBe(4)
  })
})
