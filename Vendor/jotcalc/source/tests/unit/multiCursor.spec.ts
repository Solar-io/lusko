import { describe, expect, it } from 'vitest'
import {
  addCursorVertically,
  backspaceAtCursors,
  columnAtX,
  cursorsInColumn,
  deleteAtCursors,
  insertAtCursors,
  moveCursors,
  pasteAtCursors,
} from '../../src/lib/multiCursor'

const TEXT = '8%\n8%\n8%\n8%'

describe('cursorsInColumn', () => {
  it('puts one cursor per line at the column, in either drag direction', () => {
    expect(cursorsInColumn(TEXT, 0, 3, 1)).toEqual([1, 4, 7, 10])
    expect(cursorsInColumn(TEXT, 3, 1, 1)).toEqual([4, 7, 10])
  })
  it('clamps to a short line end and to the sheet', () => {
    expect(cursorsInColumn('abcdef\nab\n\nabcd', 0, 9, 5)).toEqual([5, 9, 10, 15])
  })
})

describe('columnAtX', () => {
  const width = (s: string) => s.length * 10
  it('picks the nearest character edge', () => {
    expect(columnAtX('hello', 14, width)).toBe(1)
    expect(columnAtX('hello', 16, width)).toBe(2)
    expect(columnAtX('hello', -5, width)).toBe(0)
    expect(columnAtX('hello', 400, width)).toBe(5)
  })
})

describe('insert / backspace / delete', () => {
  it('types at every cursor', () => {
    const edit = insertAtCursors(TEXT, [1, 4, 7, 10], '9')
    expect(edit.content).toBe('89%\n89%\n89%\n89%')
    expect(edit.cursors).toEqual([2, 6, 10, 14])
  })
  it('backspace then type turns 8% into 9% on all four lines', () => {
    const back = backspaceAtCursors(TEXT, [1, 4, 7, 10])
    expect(back.content).toBe('%\n%\n%\n%')
    expect(back.cursors).toEqual([0, 2, 4, 6])
    expect(insertAtCursors(back.content, back.cursors, '9').content).toBe('9%\n9%\n9%\n9%')
  })
  it('backspace at a line start does not join lines', () => {
    const edit = backspaceAtCursors('ab\ncd', [0, 3])
    expect(edit.content).toBe('ab\ncd')
    expect(edit.cursors).toEqual([0, 3])
  })
  it('delete removes the next character; at a line end it does nothing', () => {
    const edit = deleteAtCursors('ab\ncd', [0, 2, 3])
    expect(edit.content).toBe('b\nd')
    expect(edit.cursors).toEqual([0, 1, 2])
  })
  it('adjacent cursors both backspace and merge', () => {
    const edit = backspaceAtCursors('abcd', [2, 3])
    expect(edit.content).toBe('ad')
    expect(edit.cursors).toEqual([1])
  })
})

describe('paste', () => {
  it('gives each cursor one line when the counts match', () => {
    const edit = pasteAtCursors('a\nb\nc', [1, 3, 5], '1\n2\n3')
    expect(edit.content).toBe('a1\nb2\nc3')
    expect(edit.cursors).toEqual([2, 5, 8])
  })
  it('ignores one trailing newline when matching counts', () => {
    expect(pasteAtCursors('a\nb', [1, 3], 'x\ny\n').content).toBe('ax\nby')
  })
  it('pastes the whole text at each cursor otherwise', () => {
    expect(pasteAtCursors('a\nb\nc', [1, 3, 5], 'XY').content).toBe('aXY\nbXY\ncXY')
    expect(pasteAtCursors('a\nb\nc', [1, 3, 5], '1\n2').content).toBe('a1\n2\nb1\n2\nc1\n2')
  })
})

describe('moveCursors', () => {
  const text = 'abcdef\nab\nabcd'
  it('moves left and right within lines', () => {
    expect(moveCursors(text, [2, 8, 11], 'right')).toEqual([3, 9, 12])
    expect(moveCursors(text, [0, 7], 'left')).toEqual([0, 7])
    expect(moveCursors(text, [6, 9], 'right')).toEqual([6, 9])
  })
  it('merges cursors that land on the same spot', () => {
    expect(moveCursors('abc', [0, 1], 'left')).toEqual([0])
  })
  it('moves home and end', () => {
    expect(moveCursors(text, [3, 8, 12], 'home')).toEqual([0, 7, 10])
    expect(moveCursors(text, [3, 8, 12], 'end')).toEqual([6, 9, 14])
  })
  it('moves up and down keeping the column, clamped to short lines', () => {
    expect(moveCursors(text, [5], 'down')).toEqual([9])
    expect(moveCursors(text, [3, 14], 'up')).toEqual([3, 9])
    expect(moveCursors(text, [2], 'up')).toEqual([2])
  })
})

describe('addCursorVertically', () => {
  it('adds below the lowest cursor and above the highest', () => {
    expect(addCursorVertically('abc\nabc\nabc', [1], 1)).toEqual([1, 5])
    expect(addCursorVertically('abc\nabc\nabc', [1, 5], 1)).toEqual([1, 5, 9])
    expect(addCursorVertically('abc\nabc\nabc', [5], -1)).toEqual([1, 5])
  })
  it('clamps to a short line and stops at the edge', () => {
    expect(addCursorVertically('abcd\nab', [3], 1)).toEqual([3, 7])
    expect(addCursorVertically('abc\nabc', [1], -1)).toEqual([1])
  })
})
