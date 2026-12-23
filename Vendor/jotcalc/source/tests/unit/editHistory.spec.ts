import { describe, expect, it } from 'vitest'
import { emptyHistory, recordEdit, redoEdit, undoEdit } from '../../src/lib/editHistory'
import type { EditSnapshot } from '../../src/lib/editHistory'

const at = (content: string, caret = content.length): EditSnapshot => ({
  content,
  selectionStart: caret,
  selectionEnd: caret,
})

describe('editHistory', () => {
  it('undo restores the text and selection before an edit; redo brings the edit back', () => {
    let history = recordEdit(emptyHistory(), at('200\nline1 + 1', 0), at('\n200\nline2 + 1', 1), 'type')
    const undone = undoEdit(history, at('\n200\nline2 + 1', 1))
    expect(undone?.snapshot).toEqual(at('200\nline1 + 1', 0))
    history = undone!.history
    const redone = redoEdit(history, at('200\nline1 + 1', 0))
    expect(redone?.snapshot).toEqual(at('\n200\nline2 + 1', 1))
    expect(undoEdit(redone!.history, at('\n200\nline2 + 1', 1))?.snapshot.content).toBe('200\nline1 + 1')
  })

  it('typing along one line is one step; Enter starts a new one', () => {
    let history = emptyHistory()
    history = recordEdit(history, at(''), at('1'), 'type')
    history = recordEdit(history, at('1'), at('12'), 'type')
    history = recordEdit(history, at('12'), at('123'), 'type')
    history = recordEdit(history, at('123'), at('123\n'), 'type')
    expect(history.past).toHaveLength(2)
    expect(history.past.map((snapshot) => snapshot.content)).toEqual(['', '123'])
  })

  it('a caret moved between keystrokes starts a new step; so does any non-typing edit', () => {
    let history = emptyHistory()
    history = recordEdit(history, at(''), at('ab'), 'type')
    history = recordEdit(history, at('ab', 0), at('xab', 1), 'type')
    history = recordEdit(history, at('xab', 1), at('xyab', 2), 'other')
    expect(history.past.map((snapshot) => snapshot.content)).toEqual(['', 'ab', 'xab'])
  })

  it('a change made from outside (another sheet, an import) is never undone', () => {
    const history = recordEdit(emptyHistory(), at(''), at('5'), 'type')
    expect(undoEdit(history, at('# Imported\n1'))).toBeNull()
    // The next edit starts a fresh history from that text.
    const next = recordEdit(history, at('# Imported\n1'), at('# Imported\n12'), 'type')
    expect(next.past.map((snapshot) => snapshot.content)).toEqual(['# Imported\n1'])
  })

  it('nothing to undo or redo on a fresh history', () => {
    expect(undoEdit(emptyHistory('a'), at('a'))).toBeNull()
    expect(redoEdit(emptyHistory('a'), at('a'))).toBeNull()
  })
})
