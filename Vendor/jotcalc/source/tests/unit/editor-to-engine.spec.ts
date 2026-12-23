import { describe, expect, it } from 'vitest'
import { applyEdit, changeEdit, deleteBackward, deleteForward, insertText } from '../../src/lib/editPipeline'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

/**
 * The engine reads the EDITOR'S text, not what was typed: the ledger groups
 * digits (`4096` → `4,096`) and spaces operators (`-` → ` − `) on every key.
 * Each case types its input one key at a time through `insertText` (the
 * ledger's own path), ends it with a space as a person moving on would, and
 * checks both the text the editor kept and what the engine shows for it.
 */
function typed(keys: string): string {
  let state = { content: '', caret: 0 }
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state.content.trimEnd()
}

/** What a line shows: its value and unit, or its error */
function shown(text: string): string {
  const line = evaluateDocument([text]).lines[0]
  return line.error ?? [line.display, line.unit].filter(Boolean).join(' ')
}

const cases: Array<[typedKeys: string, editorText: string, result: string]> = [
  // 1. commas in function calls (ADR-20260930-011)
  ['sqrt(4096) ', 'sqrt(4096)', '64'],
  ['max(1000, 2000) ', 'max(1000, 2000)', '2,000'],
  ['max(1000,2000) ', 'max(1000,2000)', '2,000'],
  ['abs(-2500) ', 'abs( − 2500)', '2,500'],
  ['round(1000000) ', 'round(1000000)', '1,000,000'],
  ['max(10, 1000) ', 'max(10, 1000)', '1,000'],
  ['max(1234.5, 2) ', 'max(1234.5, 2)', '1,234.5'],
  ['max(100,200) ', 'max(100,200)', 'Ambiguous comma: max(100, 200) or max(100200)'],
  ['max(1.5,200) ', 'max(1.5,200)', '200'],
  ['max(0,500) ', 'max(0,500)', '500'],
  ['20% of (1000 + 500) ', '20% of (1,000 + 500)', '300'],
  ['10% off (1000) ', '10% off (1,000)', '900'],
  ['$(1000) ', '$(1,000)', '1,000.00 USD'],
  // grouping outside calls keeps working while you type
  ['10000 ', '10,000', '10,000'],
  ['1234567 ', '1,234,567', '1,234,567'],
  ['4096 + 1 ', '4,096 + 1', '4,097'],
  // 3. comparisons stay one operator
  ['2 == 2 ', '2 == 2', '1'],
  ['3 <= 2 ', '3 <= 2', '0'],
  ['3 >= 2 ', '3 >= 2', '1'],
  ['3 != 2 ', '3 != 2', '1'],
  // 5. currency prefix precedence
  // a ratio of two amounts is a plain number (ADR-20260930-022)
  ['$10 / $5 ', '$10 ÷ $5', '2'],
  ['100 / $4 ', '100 ÷ $4', 'Money arithmetic: number / USD'],
  ['2^$3 ', '2^$3', 'Unit power: number^USD'],
  ['$10 / $0 ', '$10 ÷ $0', "Can't divide by zero"],
  // 6. scientific notation
  ['1e-7 ', '1e-7', '0.0000001'],
  ['1.5e-5 ', '1.5e-5', '0.000015'],
  ['2E3 ', '2E3', '2,000'],
  ['2.5E+3 ', '2.5E+3', '2,500'],
  ['1.5e-5 km in m ', '1.5e-5 km in m', '0.015 m'],
  ['2e-3 km in m ', '2e-3 km in m', '2 m'],
  ['3 - 1 ', '3 − 1', '2'],
  // 7. ISO dates
  ['2026-12-25 ', '2026-12-25', 'Dec 25 2026'],
  ['2026-1-5 ', '2026-1-5', 'Jan 5 2026'],
  ['2026-12-25 + 1 week ', '2026-12-25 + 1 week', 'Jan 1 2027'],
  ['2026 - 12 - 25 ', '2,026 − 12 − 25', '1,989'],
  ['1500-20-10 ', '1500-20-10', 'Invalid date: 1500-20-10'],
  ['2026-13-5 ', '2026-13-5', 'Invalid date: 2026-13-5'],
  ['2026-1-32 ', '2026-1-32', 'Invalid date: 2026-1-32'],
  ['2026-02-30 ', '2026-02-30', 'Invalid date: 2026-02-30'],
  // 8. tiny values
  ['1e-300 ', '1e-300', '1e-300'],
  // 9. prose with a date in it
  ['note (QA 2026-09-30) ', 'note (QA 2026-09-30)', 'parse error: not a calculation'],
]

describe('typed key by key through the editor, then evaluated', () => {
  for (const [keys, editorText, result] of cases) it(`typed: ${keys.trim()}`, () => {
    const text = typed(keys)
    expect(text).toBe(editorText)
    expect(shown(text)).toBe(result)
  })

  it('a = 1 / a == 1 / a: the comparison is not an assignment', () => {
    const text = typed('a = 1\na == 1\na ')
    expect(text).toBe('a = 1\na == 1\na')
    const lines = evaluateDocument(text.split('\n')).lines
    expect(lines.map((line) => line.display)).toEqual(['1', '1', '1'])
  })

  it('x = 5 / x = 10 / 0 / x + 1 names line 2 as the failure', () => {
    const text = typed('x = 5\nx = 10 / 0\nx + 1 ')
    expect(text).toBe('x = 5\nx = 10 ÷ 0\nx + 1')
    expect(evaluateDocument(text.split('\n')).lines[2].error).toBe('Line 2 has an error, so x has no value')
  })
})

/** Type `keys` from an empty sheet and keep the caret (no trailing space) */
function typedState(keys: string) {
  let state = { content: '', caret: 0 }
  for (const key of keys) state = insertText(state.content, state.caret, state.caret, key)
  return state
}

describe('removing text inside a grouped number regroups it', () => {
  it('10,000 then Backspace is 1,000', () => {
    const state = typedState('10000')
    expect(state).toEqual({ content: '10,000', caret: 6 })
    expect(deleteBackward(state.content, 6, 6)).toEqual({ content: '1,000', caret: 5 })
  })

  it('1234 then Backspace is 123', () => {
    const state = typedState('1234')
    expect(state.content).toBe('1,234')
    expect(deleteBackward(state.content, state.caret, state.caret)).toEqual({ content: '123', caret: 3 })
  })

  it('typing 9 over "234" in 1,234,567 is 19,567', () => {
    const state = typedState('1234567')
    expect(state.content).toBe('1,234,567')
    expect(insertText(state.content, 2, 5, '9')).toEqual({ content: '19,567', caret: 2 })
  })

  it('Backspace at the end of the first number in 100,000 + 200 is 10,000 + 200', () => {
    const state = typedState('100000 + 200')
    expect(state.content).toBe('100,000 + 200')
    expect(deleteBackward(state.content, 7, 7)).toEqual({ content: '10,000 + 200', caret: 6 })
  })

  it('selecting a digit and Backspace regroups too: 1,234,567 less the 4 is 123,567', () => {
    expect(deleteBackward('1,234,567', 4, 5)).toEqual({ content: '123,567', caret: 3 })
  })

  it('desktop Delete and Backspace regroup (the textarea edits, then Ledger runs applyEdit with removed)', () => {
    // Delete on the 1 of 1,234 leaves ,234 in the textarea; Ledger passes removed: true
    expect(applyEdit(',234', 0, { removed: true })).toEqual({ content: '234', caret: 0 })
    expect(applyEdit('1,000', 1, { removed: true })).toEqual({ content: '1,000', caret: 1 })
    expect(applyEdit('10,00', 5, { removed: true })).toEqual({ content: '1,000', caret: 5 })
  })

  it('the engine reads the regrouped number', () => {
    const edit = deleteBackward('10,000', 6, 6)
    expect(shown(edit.content)).toBe('1,000')
  })

  it('a comma someone types is never removed by plain typing: 1,5 stays 1,5', () => {
    expect(typedState('1,5').content).toBe('1,5')
  })

  it('numbers inside a call keep their commas when text is removed', () => {
    expect(deleteBackward('max(1,000, 25)', 13, 13)).toEqual({ content: 'max(1,000, 2)', caret: 12 })
  })
})

describe('comparisons are spaced evenly', () => {
  it('1000==1000 typed without spaces is 1,000 == 1,000', () => {
    const text = typed('1000==1000 ')
    expect(text).toBe('1,000 == 1,000')
    expect(shown(text)).toBe('1')
  })

  it('3<=4 and 3!=4 get even spaces too', () => {
    expect(typed('3<=4 ')).toBe('3 <= 4')
    expect(typed('3!=4 ')).toBe('3 != 4')
  })
})

/**
 * QA round 3 follow-ups. `changeEdit` is the Ledger's own change path: the
 * textarea applies the key, then the ledger re-runs it from the old text and
 * selection. Each case is driven through it with what the browser leaves
 * behind, as well as through the pipeline function the keypad uses.
 */
describe('cut, Delete and Backspace around group commas', () => {
  it('cutting "234" out of 1,234,567 is 1,567, not 1,,567', () => {
    // The textarea after ⌘X: the selection is gone, the caret where it began
    expect(changeEdit('1,234,567', 2, 5, '1,,567', 2)).toEqual({ content: '1,567', caret: 1 })
    expect(shown('1,567')).toBe('1,567')
  })

  it('cutting "567" leaves no trailing comma: 1,234', () => {
    expect(changeEdit('1,234,567', 6, 9, '1,234,', 6)).toEqual({ content: '1,234', caret: 5 })
  })

  it('Delete at 1|,000 removes just the comma: 1000', () => {
    expect(deleteForward('1,000', 1, 1)).toEqual({ content: '1000', caret: 1 })
    // The textarea removed only the comma
    expect(changeEdit('1,000', 1, 1, '1000', 1)).toEqual({ content: '1000', caret: 1 })
    expect(shown('1000')).toBe('1,000')
  })

  it('Backspace at 1,|000 removes just the comma: 1000', () => {
    expect(deleteBackward('1,000', 2, 2)).toEqual({ content: '1000', caret: 1 })
    expect(changeEdit('1,000', 2, 2, '1000', 1)).toEqual({ content: '1000', caret: 1 })
  })

  it('Backspace at 12,|345,678 removes just the comma: 12345,678', () => {
    expect(deleteBackward('12,345,678', 3, 3)).toEqual({ content: '12345,678', caret: 2 })
  })

  it('Delete at 12,345|,678 removes just the comma: 12,345678', () => {
    expect(deleteForward('12,345,678', 6, 6)).toEqual({ content: '12,345678', caret: 6 })
  })

  it('the next edit regroups a number whose comma was deleted', () => {
    expect(insertText('1000', 4, 4, '5')).toEqual({ content: '10,005', caret: 6 })
  })

  it('a comma inside a call is an argument separator: Delete removes it', () => {
    expect(deleteForward('max(1,000)', 5, 5)).toEqual({ content: 'max(1000)', caret: 5 })
  })

  it('a comma someone typed (1,5) is removed by Backspace like any character', () => {
    expect(deleteBackward('1,5', 2, 2)).toEqual({ content: '15', caret: 1 })
  })

  it('plain typing still goes through insertText: 10000 typed key by key', () => {
    let state = { content: '', caret: 0 }
    for (const key of '10000') {
      const value = state.content.slice(0, state.caret) + key + state.content.slice(state.caret)
      state = changeEdit(state.content, state.caret, state.caret, value, state.caret + 1)
    }
    expect(state).toEqual({ content: '10,000', caret: 6 })
  })
})

describe('a point typed inside a grouped number', () => {
  it('10,0|00 then . is 100.00 with the caret after the point', () => {
    expect(insertText('10,000', 4, 4, '.')).toEqual({ content: '100.00', caret: 4 })
    expect(changeEdit('10,000', 4, 4, '10,0.00', 5)).toEqual({ content: '100.00', caret: 4 })
    expect(shown('100.00')).toBe('100')
  })

  it('1,234,5|67 then . is 12,345.67', () => {
    expect(insertText('1,234,567', 7, 7, '.')).toEqual({ content: '12,345.67', caret: 7 })
  })

  it('a point at the end of a grouped number keeps it: 1,000.', () => {
    expect(insertText('1,000', 5, 5, '.')).toEqual({ content: '1,000.', caret: 6 })
  })
})

describe('editing a date in the middle of a line keeps it a date', () => {
  it('Backspace at the end of the year in 12/25/2026 + 1 week, then 7', () => {
    const line = '12/25/2026 + 1 week'
    const back = deleteBackward(line, 10, 10)
    expect(back).toEqual({ content: '12/25/202 + 1 week', caret: 9 })
    expect(changeEdit(line, 10, 10, '12/25/202 + 1 week', 9)).toEqual(back)
    const seven = insertText(back.content, back.caret, back.caret, '7')
    expect(seven).toEqual({ content: '12/25/2027 + 1 week', caret: 10 })
    expect(shown(seven.content)).toBe('Jan 1 2028')
  })

  it('editing the day: 12/2|5/2026 + 1 week, Backspace then 4', () => {
    const back = deleteBackward('12/25/2026 + 1 week', 4, 4)
    expect(back).toEqual({ content: '12/5/2026 + 1 week', caret: 3 })
    expect(insertText(back.content, back.caret, back.caret, '4')).toEqual({ content: '12/45/2026 + 1 week', caret: 4 })
  })

  it('due = 12/25/2026 at the end of a line: Backspace then 7', () => {
    const back = deleteBackward('due = 12/25/2026', 16, 16)
    expect(back).toEqual({ content: 'due = 12/25/202', caret: 15 })
    const seven = insertText(back.content, back.caret, back.caret, '7')
    expect(seven).toEqual({ content: 'due = 12/25/2027', caret: 16 })
    expect(shown(seven.content)).toBe('Dec 25 2027')
  })

  it('an ISO year edited mid-line: 2026|-12-25 + 1 week, Backspace then 7', () => {
    const back = deleteBackward('2026-12-25 + 1 week', 4, 4)
    expect(back).toEqual({ content: '202-12-25 + 1 week', caret: 3 })
    const seven = insertText(back.content, back.caret, back.caret, '7')
    expect(seven).toEqual({ content: '2027-12-25 + 1 week', caret: 4 })
    expect(shown(seven.content)).toBe('Jan 1 2028')
  })

  it('an ISO year deleted whole and retyped stays a date: 2026|-12-25 + 1 week', () => {
    let state = { content: '2026-12-25 + 1 week', caret: 4 }
    const seen: string[] = []
    for (let i = 0; i < 4; i += 1) {
      state = deleteBackward(state.content, state.caret, state.caret)
      seen.push(state.content)
    }
    // the year is gone: the rest is still a date being edited, not `− 12 − 25`
    expect(seen).toEqual(['202-12-25 + 1 week', '20-12-25 + 1 week', '2-12-25 + 1 week', '-12-25 + 1 week'])
    for (const key of '2027') {
      state = insertText(state.content, state.caret, state.caret, key)
    }
    expect(state).toEqual({ content: '2027-12-25 + 1 week', caret: 4 })
    expect(shown(state.content)).toBe('Jan 1 2028')
  })

  it('the same mid-line after an assignment: x = 2026|-12-25', () => {
    let state = { content: 'x = 2026-12-25', caret: 8 }
    for (let i = 0; i < 4; i += 1) state = deleteBackward(state.content, state.caret, state.caret)
    expect(state).toEqual({ content: 'x = -12-25', caret: 4 })
    for (const key of '2027') state = insertText(state.content, state.caret, state.caret, key)
    expect(state.content).toBe('x = 2027-12-25')
  })

  it('1e-7 Backspace then 7, at the end of a line and before more', () => {
    const end = deleteBackward('1e-7', 4, 4)
    expect(end).toEqual({ content: '1e-', caret: 3 })
    expect(insertText(end.content, end.caret, end.caret, '7')).toEqual({ content: '1e-7', caret: 4 })
    const mid = deleteBackward('1e-7 + 2', 4, 4)
    expect(mid).toEqual({ content: '1e- + 2', caret: 3 })
    const seven = insertText(mid.content, mid.caret, mid.caret, '7')
    expect(seven).toEqual({ content: '1e-7 + 2', caret: 4 })
    expect(evaluateDocument([seven.content]).lines[0].value).toBe(2.0000001)
  })

  it('a division still becomes ÷ once the caret leaves it: 6/2 then space', () => {
    expect(typed('6/2 + 1 ')).toBe('6 ÷ 2 + 1')
  })
})

/**
 * ADR-20260930-028: an unspaced `M/D/YY` or `M/D/YYY` run reaches the engine
 * only as a date (held while its year is edited, pasted, or older sheet
 * text), so it is refused rather than divided. Values are hardcoded.
 */
describe('a date with a short year is refused, never divided', () => {
  /** Paste: the whole text arrives in one insertText, caret at its end */
  const pasted = (text: string) => insertText('', 0, 0, text)

  it('Backspace at the end of due = 12/25/2026 leaves 12/25/202: an error, not 0.002376', () => {
    const back = deleteBackward('due = 12/25/2026', 16, 16)
    expect(back).toEqual({ content: 'due = 12/25/202', caret: 15 })
    expect(changeEdit('due = 12/25/2026', 16, 16, 'due = 12/25/202', 15)).toEqual(back)
    expect(shown(back.content)).toBe('Date with a short year: 12/25/202')
    // A line that uses due computes nothing from it
    const [, uses] = evaluateDocument([back.content, 'due + 1']).lines
    expect(uses.value).toBeUndefined()
    expect(uses.error).toBe('Line 1 has an error, so due has no value')
  })

  it('12/25/202 + 1 week after Backspace is the short-year error', () => {
    const back = deleteBackward('12/25/2026 + 1 week', 10, 10)
    expect(back.content).toBe('12/25/202 + 1 week')
    expect(shown(back.content)).toBe('Date with a short year: 12/25/202')
  })

  it('Backspace then 7 makes it a date again: Dec 25 2027', () => {
    const back = deleteBackward('due = 12/25/2026', 16, 16)
    const seven = insertText(back.content, back.caret, back.caret, '7')
    expect(seven.content).toBe('due = 12/25/2027')
    expect(shown(seven.content)).toBe('Dec 25 2027')
  })

  it.each([
    ['12/25/26', 'Date with a short year: 12/25/26'],
    ['10/5/25', 'Date with a short year: 10/5/25'],
    ['12/25/202', 'Date with a short year: 12/25/202'],
    ['1/1/99', 'Date with a short year: 1/1/99'],
  ])('pasted %s stays unspaced and is refused', (text, error) => {
    const state = pasted(text)
    expect(state.content).toBe(text)
    expect(shown(state.content)).toBe(error)
  })

  it('13/5/25 is not a date shape (no month 13): division, 0.104', () => {
    expect(pasted('13/5/25').content).toBe('13/5/25')
    expect(shown('13/5/25')).toBe('0.104')
  })

  it('12/32/25 names no day of any month: division, as before', () => {
    expect(shown('12/32/25')).toBe('0.015')
  })

  it('a one-digit third part is division: 10/2/2 is 2.5, 1/2/3 + 1 is 1.166667', () => {
    expect(pasted('10/2/2').content).toBe('10/2/2')
    expect(shown('10/2/2')).toBe('2.5')
    expect(shown('1/2/3 + 1')).toBe('1.166667')
    expect(typed('10/2/2 ')).toBe('10 ÷ 2 ÷ 2')
    expect(shown(typed('10/2/2 '))).toBe('2.5')
  })

  it('typed division is spaced and stays a number', () => {
    expect(typed('10 / 5 / 25 ')).toBe('10 ÷ 5 ÷ 25')
    expect(shown(typed('10 / 5 / 25 '))).toBe('0.08')
    // Typed without spaces and not date-shaped (a one-digit third part), the
    // key after it spaces it as division. `10/5/25` is date-shaped (month 10,
    // day 5), so it stays whole and is refused as a short-year date (unit-math
    // QA, 2026-10-01: a spaced short-year date became a duration in `+ 1 week`)
    expect(typed('10/2/2 ')).toBe('10 ÷ 2 ÷ 2')
    expect(shown(typed('10/2/2 '))).toBe('2.5')
    expect(typed('10/5/25 ')).toBe('10/5/25')
    expect(shown(typed('10/5/25 '))).toBe('Date with a short year: 10/5/25')
    expect(shown('10 / 5 / 25')).toBe('0.08')
    expect(shown('12 / 25 / 2026')).toBe('0.00023692')
    expect(shown('12 ÷ 25 ÷ 202')).toBe('0.002376')
    expect(shown('10 ÷ 5 ÷ 25')).toBe('0.08')
  })

  it('4-digit years are unchanged: a date, an invalid date, a day-first date', () => {
    expect(shown(typed('12/25/2026'))).toBe('Dec 25 2026')
    expect(shown('2/30/2026')).toBe('Invalid date: 2/30/2026')
    expect(shown('25/12/2026')).toBe('Dates are month/day/year: 25/12/2026')
  })

  it('days until a short-year date is refused too', () => {
    expect(shown('days until 12/25/26')).toBe('Date with a short year: 12/25/26')
  })

  it('a longer slash chain or a decimal year is not a short-year date', () => {
    expect(shown('1/12/25/202')).toBe('0.0000165017')
    expect(shown('12/25/20.5')).toBe('0.023415')
  })
})
