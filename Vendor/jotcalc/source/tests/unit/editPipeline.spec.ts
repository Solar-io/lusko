import { describe, expect, it } from 'vitest'
import {
  applyEdit,
  deleteBackward,
  insertText,
  operatorPrepend,
  sheetVariables,
} from '../../src/lib/editPipeline'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

describe('insertText', () => {
  it('inserting * between 4 and 5 yields "4 × 5" with the caret after it', () => {
    // Caret sits right after the inserted operator, which is now ` ×`.
    expect(insertText('45', 1, 1, '*')).toEqual({ content: '4 × 5', caret: 3 })
  })

  it('replaces a selection and leaves plain text alone', () => {
    expect(insertText('rent = old', 7, 10, 'new')).toEqual({ content: 'rent = new', caret: 10 })
    expect(insertText('', 0, 0, 'shared')).toEqual({ content: 'shared', caret: 6 })
    // Heading lines pass through the pipeline untouched.
    expect(insertText('# a', 3, 3, '*b')).toEqual({ content: '# a*b', caret: 5 })
  })
})

describe('applyEdit', () => {
  it('carries the caret past characters the auto-expand inserted before it', () => {
    expect(applyEdit('2*3', 3)).toEqual({ content: '2 × 3', caret: 5 })
    expect(applyEdit('rate=', 5)).toEqual({ content: 'rate =', caret: 6 })
    expect(applyEdit('plain', 2)).toEqual({ content: 'plain', caret: 2 })
  })
})

/** Type `keys` one at a time at the caret, the way the textarea delivers them. */
function typeKeys(start: { content: string; caret: number }, keys: string) {
  let state = start
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state
}

describe('typing key by key', () => {
  it('/ then / then text at the start of a line yields a // note', () => {
    expect(typeKeys({ content: '', caret: 0 }, '/')).toEqual({ content: '/', caret: 1 })
    expect(typeKeys({ content: '', caret: 0 }, '//')).toEqual({ content: '//', caret: 2 })
    expect(typeKeys({ content: '', caret: 0 }, '// two more quotes')).toEqual({
      content: '// two more quotes',
      caret: 18,
    })
    // On a later line too, below text that is not a calculation.
    expect(typeKeys({ content: '# Trip\n', caret: 7 }, '// note')).toEqual({ content: '# Trip\n// note', caret: 14 })
  })

  it('a // note can be typed below a result, where the first / prepends the line reference', () => {
    // The keydown handler hands the first `/` to operatorPrepend…
    const prepend = operatorPrepend('2 + 3\n', 6, { key: '/' }, evaluateDocument(['2 + 3', '']).lines)
    expect(prepend).toBe('line1 / ')
    const afterFirst = insertText('2 + 3\n', 6, 6, 'line1 / ')
    expect(afterFirst).toEqual({ content: '2 + 3\nline1 ÷ ', caret: 14 })
    // …and the second one is typed as usual (the line is no longer empty).
    const afterResults = evaluateDocument(afterFirst.content.split('\n')).lines
    expect(operatorPrepend(afterFirst.content, afterFirst.caret, { key: '/' }, afterResults)).toBeNull()
    expect(typeKeys(afterFirst, '/')).toEqual({ content: '2 + 3\n//', caret: 8 })
    expect(typeKeys(afterFirst, '/ second quote')).toEqual({ content: '2 + 3\n// second quote', caret: 21 })
    // A number after the prepend is still a division.
    expect(typeKeys(afterFirst, '4')).toEqual({ content: '2 + 3\nline1 ÷ 4', caret: 15 })
  })

  it('a year in a date is typed without a thousands separator', () => {
    expect(typeKeys({ content: '', caret: 0 }, 'start = Oct 12 2026')).toEqual({
      content: 'start = Oct 12 2026',
      caret: 19,
    })
    // …while a bare four-digit number still gets one.
    expect(typeKeys({ content: '', caret: 0 }, 'x = 2026')).toEqual({ content: 'x = 2,026', caret: 9 })
  })
})

describe('operatorPrepend', () => {
  /** Engine results for `text`, the way the ledger hands them over. */
  const resultsFor = (text: string) => evaluateDocument(text.split('\n')).lines
  const press = (key: string, mods: { metaKey?: boolean; ctrlKey?: boolean; altKey?: boolean } = {}) => ({
    key,
    ...mods,
  })

  it('+ on an empty line prepends the previous line reference', () => {
    expect(operatorPrepend('5\n', 2, press('+'), resultsFor('5\n'))).toBe('line1 + ')
    expect(operatorPrepend('5\n   ', 5, press('*'), resultsFor('5\n   '))).toBe('line1 * ')
    expect(operatorPrepend('5\n', 2, press('-'), resultsFor('5\n'))).toBe('line1 - ')
    expect(operatorPrepend('5\n', 2, press('/'), resultsFor('5\n'))).toBe('line1 / ')
  })

  it('does nothing mid-line, without a previous result, or for other keys', () => {
    expect(operatorPrepend('5\n3', 3, press('+'), resultsFor('5\n3'))).toBeNull()
    expect(operatorPrepend('5\n', 2, press('+'), undefined)).toBeNull()
    expect(operatorPrepend('5\n', 2, press('+'), [])).toBeNull()
    expect(operatorPrepend('5\n', 2, press('a'), resultsFor('5\n'))).toBeNull()
    expect(operatorPrepend('5\n', 2, press('='), resultsFor('5\n'))).toBeNull()
    // Line 1 has no line above it.
    expect(operatorPrepend('', 0, press('-'), resultsFor(''))).toBeNull()
  })

  it('an operator at the start of a line that already has text is typed as usual', () => {
    // QA repro: caret at column 1 of line 3 (`b = 20`), typing `/`.
    const content = '# Repro\na = 10\nb = 20'
    expect(operatorPrepend(content, 15, press('/'), resultsFor(content))).toBeNull()
    expect(operatorPrepend(content, 15, press('+'), resultsFor(content))).toBeNull()
  })

  it('a key with ⌘, Ctrl or Alt held never prepends', () => {
    const results = resultsFor('5\n')
    expect(operatorPrepend('5\n', 2, press('/', { metaKey: true }), results)).toBeNull()
    expect(operatorPrepend('5\n', 2, press('/', { ctrlKey: true }), results)).toBeNull()
    expect(operatorPrepend('5\n', 2, press('-', { altKey: true }), results)).toBeNull()
  })

  it('references the nearest valued line above the caret, not the last line of the sheet', () => {
    const content = '# Sheet\na = 10\n// note\nbad = nope × 2\n\n\nb = 20\nc = 30'
    const results = resultsFor(content)
    expect(results).toHaveLength(8)
    // Caret on line 5 (empty): line 4 is an error, line 3 a note, line 2 has a value.
    const line5 = '# Sheet\na = 10\n// note\nbad = nope × 2\n'.length
    expect(operatorPrepend(content, line5, press('+'), results)).toBe('line2 + ')
    // Line 6: line 5 above it is empty, so still line 2.
    expect(operatorPrepend(content, line5 + 1, press('*'), results)).toBe('line2 * ')
  })

  it('a date line is not a number to continue from', () => {
    const content = 'start = 10/12/2026\n'
    expect(operatorPrepend(content, content.length, press('+'), resultsFor(content))).toBeNull()
  })
})

describe('typing / at the start of a line that has text', () => {
  it('// at column 1 of `b = 20` makes the line a note', () => {
    const start = { content: '# Repro\na = 10\nb = 20', caret: 15 }
    expect(typeKeys(start, '/')).toEqual({ content: '# Repro\na = 10\n/b = 20', caret: 16 })
    expect(typeKeys(start, '//')).toEqual({ content: '# Repro\na = 10\n//b = 20', caret: 17 })
  })
})

describe('deleteBackward', () => {
  it('deleteBackward removes a selection, or one character, and remaps the caret', () => {
    // One character before a collapsed caret.
    expect(deleteBackward('hello', 5, 5)).toEqual({ content: 'hell', caret: 4 })
    expect(deleteBackward('hello', 2, 2)).toEqual({ content: 'hllo', caret: 1 })
    // A selection, in either direction.
    expect(deleteBackward('hello world', 5, 11)).toEqual({ content: 'hello', caret: 5 })
    expect(deleteBackward('hello world', 11, 5)).toEqual({ content: 'hello', caret: 5 })
    // Nothing to delete at the very start.
    expect(deleteBackward('abc', 0, 0)).toEqual({ content: 'abc', caret: 0 })
    // The result goes back through the pipeline: the digits join into one
    // number, gain separators, and the caret moves along with its prefix.
    expect(deleteBackward('1000x000', 5, 5)).toEqual({ content: '1,000,000', caret: 5 })
  })
})

describe('sheetVariables', () => {
  it('lists assigned names once each, in document order', () => {
    expect(
      sheetVariables(['# Trip', 'nights = 6', '  rate = 138', 'nights = 7', 'rate × nights', '// x = 1 is a note']),
    ).toEqual(['nights', 'rate'])
  })
})
