import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { rowValue } from '../../src/lib/rowValue'
import { deriveSummary } from '../../src/lib/summary'
import { KITCHEN_LINES } from './fixtures/sheets'

describe('rowValue (what a ledger row shows in the value column)', () => {
  it('a calculation shows its number and its unit separately', () => {
    expect(rowValue({ line: 1, raw: 'tile = $1.2k', type: 'calc', display: '1,200.00', unit: 'USD' })).toEqual({
      kind: 'value',
      number: '1,200.00',
      unit: 'USD',
    })
    expect(rowValue({ line: 1, raw: '2 + 3', type: 'calc', display: '5' })).toEqual({
      kind: 'value',
      number: '5',
      unit: null,
    })
  })

  it('an error shows the plain reason and names the offending word', () => {
    expect(
      rowValue({
        line: 18,
        raw: 'disposal = dumpster × 2',
        type: 'calc',
        error: 'undefined variable: dumpster',
        errorShort: 'undef dumpster',
      }),
    ).toEqual({
      kind: 'error',
      reason: 'dumpster is not defined',
      nextStep: 'Give it a value on an earlier line, or replace it with a number.',
      token: 'dumpster',
    })
    // A parse error blames the whole line.
    expect(rowValue({ line: 1, raw: '5 + × 2', type: 'calc', error: 'parse error [1:5]: Expected EOF' })).toEqual({
      kind: 'error',
      reason: "JotCalc can't read this line",
      nextStep: 'Check for a missing number, operator or bracket, or start the line with // to make it a note.',
      token: null,
    })
  })

  it('N4: a row referring to a failed line says that line has an error (engine end to end)', () => {
    const lines = evaluateDocument(['# Trip', 'price = 5 kg in EUR', 'line2 × 2']).lines
    expect(rowValue(lines[2], { sheet: lines })).toEqual({
      kind: 'error',
      reason: "Line 2 has an error, so this can't use it",
      nextStep: 'Fix line 2, or replace line2 with a number.',
      token: 'line2',
    })
  })

  it('an error on the line still being typed is pending, not an error', () => {
    const typing = { line: 1, raw: 'total = re', type: 'calc' as const, error: 'undefined variable: re' }
    expect(rowValue(typing, { pending: true })).toEqual({ kind: 'pending' })
    expect(rowValue(typing, { pending: false }).kind).toBe('error')
    // Pending only ever replaces an error: a clean line keeps its value.
    expect(rowValue({ line: 1, raw: '2 + 3', type: 'calc', display: '5' }, { pending: true })).toEqual({
      kind: 'value',
      number: '5',
      unit: null,
    })
  })

  it('a ## heading shows its section total; the # title shows nothing', () => {
    const section = { line: 5, raw: '## Materials', type: 'heading' as const, subtotal: 6590 }
    expect(rowValue(section, { sectionTotals: [{ unit: 'USD', sum: 9712, count: 4 }] })).toEqual({
      kind: 'section',
      number: '9,712.00',
      unit: 'USD',
    })
    expect(
      rowValue(section, {
        sectionTotals: [
          { unit: 'USD', sum: 9712, count: 4 },
          { unit: 'in', sum: 48, count: 1 },
        ],
      }),
    ).toEqual({ kind: 'section-mixed' })
    // A section with no values yet stays blank.
    expect(rowValue(section, { sectionTotals: [] })).toEqual({ kind: 'none' })
    expect(rowValue(section)).toEqual({ kind: 'none' })
    // The `#` title is not a section: blank even if it were handed a total.
    expect(
      rowValue(
        { line: 1, raw: '# Kitchen remodel', type: 'heading', subtotal: 15152 },
        { sectionTotals: [{ unit: 'USD', sum: 15152, count: 8 }] },
      ),
    ).toEqual({ kind: 'none' })
  })

  it('notes, labels and blank lines show nothing', () => {
    expect(rowValue({ line: 1, raw: '// c', type: 'comment' })).toEqual({ kind: 'none' })
    expect(rowValue({ line: 1, raw: 'lbl:', type: 'label' })).toEqual({ kind: 'none' })
    expect(rowValue({ line: 1, raw: '', type: 'empty' })).toEqual({ kind: 'none' })
    expect(rowValue(undefined)).toEqual({ kind: 'none' })
  })

  it('the Kitchen remodel headings read 9,712.00 / 5,100.00 / 340.00 USD (Main artboard)', () => {
    const results = evaluateDocument(KITCHEN_LINES, 'en-US').lines
    const sections = deriveSummary(results, null).sections
    expect(sections).toHaveLength(3)
    const shown = sections.map((section) =>
      rowValue(results[section.line - 1], { sectionTotals: section.totals, locale: 'en-US' }),
    )
    expect(shown).toEqual([
      { kind: 'section', number: '9,712.00', unit: 'USD' },
      { kind: 'section', number: '5,100.00', unit: 'USD' },
      { kind: 'section', number: '340.00', unit: 'USD' },
    ])
  })
})
