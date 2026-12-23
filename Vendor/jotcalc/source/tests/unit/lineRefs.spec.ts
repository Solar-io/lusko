import { describe, expect, it } from 'vitest'
import { mapLines, moveLine, moveMapping, renumberAfterEdit, renumberReferences } from '../../src/lib/lineRefs'

/**
 * ADR-20260930-003: `lineN` references keep pointing at the same line when
 * lines are inserted, deleted, moved or pasted. Expected texts are written out.
 */

const text = (...lines: string[]) => lines.join('\n')

describe('mapLines', () => {
  it('a line inserted above shifts every line below it by one', () => {
    const mapping = mapLines(text('a = 1', 'b = 2', 'c = 3'), text('a = 1', '', 'b = 2', 'c = 3'), 1)
    expect(mapping).toEqual([0, 2, 3])
  })

  it('a deleted line maps to null and the lines below move up', () => {
    expect(mapLines(text('a', 'b', 'c', 'd'), text('a', 'c', 'd'), 1)).toEqual([0, null, 1, 2])
  })

  it('splitting a line keeps it on its first half; joining two keeps the first and deletes the second', () => {
    expect(mapLines(text('x', 'abcdef', 'y'), text('x', 'abc', 'def', 'y'), 1)).toEqual([0, 1, 3])
    expect(mapLines(text('x', 'abc', 'def', 'y'), text('x', 'abcdef', 'y'), 1)).toEqual([0, 1, null, 2])
  })

  it('the same number of lines maps each line to itself', () => {
    expect(mapLines(text('a', 'b'), text('c', 'd'))).toEqual([0, 1])
  })

  it('of two identical lines, the one the edit was on is the one deleted', () => {
    expect(mapLines(text('5', '5', 'x'), text('5', 'x'), 0)).toEqual([null, 0, 1])
    expect(mapLines(text('5', '5', 'x'), text('5', 'x'), 1)).toEqual([0, null, 1])
  })

  it('moveMapping: line 1 dragged to the end', () => {
    expect(moveMapping(4, 0, 3)).toEqual([3, 0, 1, 2])
  })
})

describe('renumberAfterEdit', () => {
  it('Enter above line3 + 1 renumbers it to line4 + 1', () => {
    const before = text('# Trip', 'a = 5', '200', 'line3 + 1')
    const after = text('# Trip', 'a = 5', '', '200', 'line3 + 1')
    // The caret is at the start of the new empty line 3.
    const caret = '# Trip\na = 5\n'.length
    expect(renumberAfterEdit(before, after, caret, 2)).toEqual({
      content: text('# Trip', 'a = 5', '', '200', 'line4 + 1'),
      caret,
    })
  })

  it('a reference to a deleted line becomes line0', () => {
    const before = text('200', '300', 'line2 × 2', 'line1 + line3')
    const after = text('200', 'line2 × 2', 'line1 + line3')
    expect(renumberAfterEdit(before, after, 4, 1).content).toBe(text('200', 'line0 × 2', 'line1 + line2'))
  })

  it('notes and headings keep their text; so do newly pasted lines and look-alike names', () => {
    const before = text('10', '// see line1', '# line1 notes', 'baseline1 = 4', 'line1 + baseline1')
    const after = text('pasted = line1', '10', '// see line1', '# line1 notes', 'baseline1 = 4', 'line1 + baseline1')
    expect(renumberAfterEdit(before, after, 0, 0).content).toBe(
      text('pasted = line1', '10', '// see line1', '# line1 notes', 'baseline1 = 4', 'line2 + baseline1'),
    )
  })

  it('a reference that grows a digit before the caret pushes the caret along', () => {
    const lines = Array.from({ length: 9 }, (_, index) => String(index + 1))
    const before = text(...lines, 'line9 + 1')
    const after = text('', ...lines, 'line9 + 1')
    // Caret at the end of the last line.
    const caret = after.length
    const result = renumberAfterEdit(before, after, caret, 0)
    expect(result.content).toBe(text('', ...lines, 'line10 + 1'))
    expect(result.caret).toBe(caret + 1)
  })

  it('a reference that grows on a line above the caret pushes the caret along too', () => {
    const lines = Array.from({ length: 9 }, (_, index) => String(index + 1))
    const before = text(...lines, 'line9 + 1', 'x = 5')
    const after = text('', ...lines, 'line9 + 1', 'x = 5')
    const caret = after.length
    const result = renumberAfterEdit(before, after, caret, 0)
    expect(result.content).toBe(text('', ...lines, 'line10 + 1', 'x = 5'))
    expect(result.caret).toBe(caret + 1)
    expect(result.content.slice(result.caret - 5)).toBe('x = 5')
  })

  it('nothing to do when no line moved', () => {
    expect(renumberAfterEdit('line1 + 1', 'line1 + 12', 10)).toEqual({ content: 'line1 + 12', caret: 10 })
  })
})

describe('moveLine and renumberReferences', () => {
  it('dragging line 1 below line 3 keeps line1 + 1 pointing at the moved line', () => {
    expect(moveLine(text('200', 'x = 5', 'line1 + 1'), 0, 2)).toBe(text('x = 5', 'line3 + 1', '200'))
  })

  it('an out-of-range move returns the text unchanged', () => {
    expect(moveLine(text('a', 'b'), 0, 5)).toBe(text('a', 'b'))
  })

  it('references past the old end and line0 are left alone', () => {
    expect(renumberReferences('line0 + line7 + line1', [1])).toBe('line0 + line7 + line2')
  })
})
