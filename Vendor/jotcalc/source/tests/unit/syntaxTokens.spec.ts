import { describe, expect, it } from 'vitest'
import { normalizeInput } from '../../src/lib/normalizeInput'
import { copyTextForResult } from '../../src/lib/rowValue'
import { caretPosition, deriveSheetTitle, sheetNameFor } from '../../src/lib/sheetText'
import { tokenizeLine } from '../../src/lib/tokenize'

const kindsOf = (line: string, known?: ReadonlySet<string>) => tokenizeLine(line, known).map((token) => token.kind)
const textsOf = (line: string, known?: ReadonlySet<string>) => tokenizeLine(line, known).map((token) => token.text)

describe('tokenizeLine (syntax classes)', () => {
  it('classifies numbers (plain, SI-suffixed, grouped)', () => {
    expect(kindsOf('92k')).toEqual(['number'])
    expect(kindsOf('1,400')).toEqual(['number'])
    expect(kindsOf('2.5')).toEqual(['number'])
  })

  it('$ is a unit token', () => {
    // A leading currency sign is the unit of its number and takes unit ink.
    expect(tokenizeLine('$148')).toEqual([
      { text: '$', kind: 'unit' },
      { text: '148', kind: 'number' },
    ])
    expect(tokenizeLine('$1.2k')).toEqual([
      { text: '$', kind: 'unit' },
      { text: '1.2k', kind: 'number' },
    ])
    expect(tokenizeLine('€9.50')).toEqual([
      { text: '€', kind: 'unit' },
      { text: '9.50', kind: 'number' },
    ])
    expect(tokenizeLine('£2,150')).toEqual([
      { text: '£', kind: 'unit' },
      { text: '2,150', kind: 'number' },
    ])
    expect(kindsOf('tile = $1.2k')).toEqual(['variable', 'plain', 'operator', 'plain', 'unit', 'number'])
  })

  it('classifies the assigned variable and the = operator separately', () => {
    // Post auto-expand form (spaced)…
    expect(kindsOf('rate = 92k')).toEqual(['variable', 'plain', 'operator', 'plain', 'number'])
    // …and the fused pre-expand form `rate=` (old variableAssignRegex shape)
    expect(kindsOf('rate=')).toEqual(['variable', 'operator'])
  })

  it('a referenced known variable is a variable token', () => {
    const known = new Set(['flights', 'shared'])
    // Without the sheet's names, a bare word is plain.
    expect(kindsOf('flights + shared')).toEqual(['plain', 'plain', 'operator', 'plain', 'plain'])
    expect(kindsOf('flights + shared', known)).toEqual(['variable', 'plain', 'operator', 'plain', 'variable'])
    // Only exact names: a longer word that starts with one stays plain.
    expect(kindsOf('flightsx + 1', known)).toEqual(['plain', 'plain', 'operator', 'plain', 'number'])
    // Inside brackets too (the Focus artboard's `(flights + shared + s…`).
    expect(tokenizeLine('(flights + sh', known)).toEqual([
      { text: '(', kind: 'operator' },
      { text: 'flights', kind: 'variable' },
      { text: ' ', kind: 'plain' },
      { text: '+', kind: 'operator' },
      { text: ' ', kind: 'plain' },
      { text: 'sh', kind: 'plain' },
    ])
  })

  it('splits brackets off as operator tokens', () => {
    expect(tokenizeLine('(a + b)')).toEqual([
      { text: '(', kind: 'operator' },
      { text: 'a', kind: 'plain' },
      { text: ' ', kind: 'plain' },
      { text: '+', kind: 'operator' },
      { text: ' ', kind: 'plain' },
      { text: 'b', kind: 'plain' },
      { text: ')', kind: 'operator' },
    ])
    expect(textsOf('sqrt(16)')).toEqual(['sqrt', '(', '16', ')'])
    expect(kindsOf('sqrt(16)')).toEqual(['plain', 'operator', 'number', 'operator'])
    // An argument comma is split off its word, so the word can be classified.
    expect(tokenizeLine('addDays(start, 42)', new Set(['start']))).toEqual([
      { text: 'addDays', kind: 'plain' },
      { text: '(', kind: 'operator' },
      { text: 'start', kind: 'variable' },
      { text: ',', kind: 'operator' },
      { text: ' ', kind: 'plain' },
      { text: '42', kind: 'number' },
      { text: ')', kind: 'operator' },
    ])
    // A comma inside a number is part of the number.
    expect(tokenizeLine('1,400')).toEqual([{ text: '1,400', kind: 'number' }])
  })

  it('classifies Unicode display operators as operators', () => {
    expect(kindsOf('4 × 5')).toEqual(['number', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('9 ÷ 2')).toEqual(['number', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('7 − 2')).toEqual(['number', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('6 + 1')).toEqual(['number', 'plain', 'operator', 'plain', 'number'])
  })

  it('classifies conversion keywords `to` and `in` as operators', () => {
    // `in` after a number is inches unless a conversion target follows it
    // (design §10): here it is the unit and `to` is the keyword
    expect(kindsOf('48 in to cm')).toEqual([
      'number',
      'plain',
      'unit',
      'plain',
      'operator',
      'plain',
      'unit',
    ])
    expect(kindsOf('12 in in cm')).toEqual(['number', 'plain', 'unit', 'plain', 'operator', 'plain', 'unit'])
    expect(kindsOf('5 in EUR')).toEqual(['number', 'plain', 'operator', 'plain', 'unit'])
    expect(kindsOf('stay in USD', new Set(['stay']))).toEqual(['variable', 'plain', 'operator', 'plain', 'unit'])
  })

  it('inks units by the engine table (ADR-20260930-019)', () => {
    // glued number and unit split; SI suffixes stay number ink
    expect(tokenizeLine('5km')).toEqual([
      { text: '5', kind: 'number' },
      { text: 'km', kind: 'unit' },
    ])
    expect(kindsOf('3m')).toEqual(['number', 'unit'])
    expect(kindsOf('5g')).toEqual(['number', 'unit'])
    expect(kindsOf('100°F')).toEqual(['number', 'unit'])
    expect(kindsOf('5gb')).toEqual(['number', 'unit'])
    expect(kindsOf('10M')).toEqual(['number'])
    expect(kindsOf('300K')).toEqual(['number'])
    expect(kindsOf('92k')).toEqual(['number'])
    // a rate written as one piece, and the shorthand target
    expect(tokenizeLine('$25/h')).toEqual([
      { text: '$', kind: 'unit' },
      { text: '25', kind: 'number' },
      { text: '/', kind: 'operator' },
      { text: 'h', kind: 'unit' },
    ])
    expect(kindsOf('to /day')).toEqual(['operator', 'plain', 'operator', 'unit'])
    // `per` is an operator; words from the table are unit ink, any case rule included
    expect(kindsOf('$25 per hour')).toEqual(['unit', 'number', 'plain', 'operator', 'plain', 'unit'])
    expect(kindsOf('5 KM')).toEqual(['number', 'plain', 'unit'])
    expect(kindsOf('100 °F')).toEqual(['number', 'plain', 'unit'])
    expect(kindsOf('1 m²')).toEqual(['number', 'plain', 'unit'])
    // `w` is not watts any more, `W` is
    expect(kindsOf('5 w')).toEqual(['number', 'plain', 'plain'])
    expect(kindsOf('5 W')).toEqual(['number', 'plain', 'unit'])
  })

  it('inks of, off and on as operators after a percent, a bracket or a name', () => {
    expect(kindsOf('20% of 100')).toEqual(['plain', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('20% off 50')).toEqual(['plain', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('(5%) on 50')).toEqual(['operator', 'plain', 'operator', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('vat on 50', new Set(['vat']))).toEqual(['variable', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('line1 of 50')).toEqual(['line-ref', 'plain', 'operator', 'plain', 'number'])
    // Ordinary words in a label stay plain
    expect(kindsOf('Spend on food:')).toEqual(['plain', 'plain', 'plain', 'plain', 'plain'])
  })

  it('classifies unit words', () => {
    expect(kindsOf('9 km')).toEqual(['number', 'plain', 'unit'])
    expect(kindsOf('2.5 gal')).toEqual(['number', 'plain', 'unit'])
    expect(kindsOf('121.92 cm')).toEqual(['number', 'plain', 'unit'])
  })

  it('classifies lineN references as line-ref chips', () => {
    expect(kindsOf('line4 × 12')).toEqual(['line-ref', 'plain', 'operator', 'plain', 'number'])
    expect(kindsOf('line12')).toEqual(['line-ref'])
    // not a reference: `line` alone or `lineX`
    expect(kindsOf('line x')).toEqual(['plain', 'plain', 'plain'])
  })

  it('splits natural-date suffixes into number + unit ink (`200d`, `2w`, `6m`, `1y`)', () => {
    expect(tokenizeLine('200d')).toEqual([
      { text: '200', kind: 'number' },
      { text: 'd', kind: 'unit' },
    ])
    expect(tokenizeLine('2w')).toEqual([
      { text: '2', kind: 'number' },
      { text: 'w', kind: 'unit' },
    ])
    expect(tokenizeLine('6m')).toEqual([
      { text: '6', kind: 'number' },
      { text: 'm', kind: 'unit' },
    ])
    expect(tokenizeLine('1y')).toEqual([
      { text: '1', kind: 'number' },
      { text: 'y', kind: 'unit' },
    ])
  })

  it('colors `today` and the `days until` phrase in unit ink', () => {
    expect(kindsOf('today')).toEqual(['unit'])
    expect(kindsOf('today + 200d')).toEqual([
      'unit',
      'plain',
      'operator',
      'plain',
      'number',
      'unit',
    ])
    expect(kindsOf('days until 12/1/2026')).toEqual([
      'unit',
      'plain',
      'unit',
      'plain',
      'plain',
    ])
    expect(kindsOf('days since 12/1/2026').slice(0, 3)).toEqual(['unit', 'plain', 'unit'])
  })

  it('# is a muted mark', () => {
    // The hash (with the space after it) is its own token so it can be muted;
    // the title text follows as the heading.
    expect(tokenizeLine('# Trip budget')).toEqual([
      { text: '# ', kind: 'mark' },
      { text: 'Trip budget', kind: 'heading' },
    ])
    expect(tokenizeLine('#')).toEqual([{ text: '#', kind: 'mark' }])
    expect(tokenizeLine('#Tight')).toEqual([
      { text: '#', kind: 'mark' },
      { text: 'Tight', kind: 'heading' },
    ])
    expect(tokenizeLine('  # Indented')).toEqual([
      { text: '  # ', kind: 'mark' },
      { text: 'Indented', kind: 'heading' },
    ])
  })

  it('keeps `##`/`###` sections as one token', () => {
    expect(kindsOf('## Fuel')).toEqual(['section'])
    expect(kindsOf('### Nested')).toEqual(['section'])
    // indented headings still count
    expect(kindsOf('  ## Fuel')).toEqual(['section'])
  })

  it('classifies // comments', () => {
    expect(kindsOf('// rough estimate')).toEqual(['comment'])
  })

  it('leaves unknown words plain', () => {
    expect(kindsOf('fuel_rate + 3')).toEqual(['plain', 'plain', 'operator', 'plain', 'number'])
  })

  it('token texts always concatenate back to the line', () => {
    // The rendered row lies under a textarea holding the same string: a token
    // may split the line, it may never drop or add a character.
    const corpus = [
      '',
      ' ',
      '(a + b)',
      '((a))',
      'a)',
      '(',
      '$1.2k',
      '€5',
      '£1,200.50',
      '$5d',
      '# T',
      '#',
      '#Title',
      '  # spaced  ',
      '## S',
      '  ### Nested',
      '// note (with brackets)',
      'rate=',
      'rate = 92k',
      '  indented = 4',
      'sqrt(16) + min(a, b)',
      'date("2026-12-01") + 1',
      'days until 12/1/2026',
      'today + 2w',
      'line4 × 12',
      '48 in to cm',
      'disposal = dumpster × 2',
      'cabinets = 14 × $385',
      '\ttab\tseparated  words',
      'see https://example.com/a(b)',
    ]
    expect(corpus).toHaveLength(30)
    const known = new Set(['a', 'rate', 'dumpster'])
    for (const line of corpus) {
      expect(textsOf(line).join(''), `bare: ${JSON.stringify(line)}`).toBe(line)
      expect(textsOf(line, known).join(''), `with variables: ${JSON.stringify(line)}`).toBe(line)
    }
  })
})

describe('normalizeInput (auto-expand on type)', () => {
  it('expands operators with spacing and Unicode display forms', () => {
    expect(normalizeInput('4*5')).toBe('4 × 5')
    expect(normalizeInput('6/2')).toBe('6 ÷ 2')
    expect(normalizeInput('7-2')).toBe('7 − 2')
    expect(normalizeInput('seats=1.4k')).toBe('seats = 1.4k')
    // Unicode glyphs participate in the spacing pass too: a `*` converted one
    // keystroke earlier must still gain its trailing space when the operand
    // arrives (`4*5` types as `4*` -> `4 ×` -> `4 ×5` -> must self-heal).
    expect(normalizeInput('4 ×5')).toBe('4 × 5')
    expect(normalizeInput('2,059.96 ×2')).toBe('2,059.96 × 2')
  })

  it('defers slash transforms on a digit/slash cluster still being typed (caret-aware)', () => {
    // Mid-typing `12/1/2` (caret at end): may still grow into `12/1/2026`,
    // so nothing is spaced, converted, or grouped yet.
    expect(normalizeInput('days until 12/1/2', 17)).toBe('days until 12/1/2')
    expect(normalizeInput('12/1/', 5)).toBe('12/1/')
    // Once the cluster is ended (space / newline), the decision is made:
    // a plain division converts…
    expect(normalizeInput('6/2 ', 4)).toBe('6 ÷ 2 ')
    // …and a complete date literal is protected.
    expect(normalizeInput('days until 12/1/2026 ', 21)).toBe('days until 12/1/2026 ')
  })

  it('leaves a lone / at the start of a line alone: it may be the first half of //', () => {
    expect(normalizeInput('/', 1)).toBe('/')
    expect(normalizeInput('  /', 3)).toBe('  /')
    expect(normalizeInput('2 + 3\n/', 7)).toBe('2 + 3\n/')
    // The second slash makes it a note, which then passes through untouched.
    expect(normalizeInput('//', 2)).toBe('//')
    expect(normalizeInput('// 4*5 note', 11)).toBe('// 4*5 note')
    // Anything else after the slash and it is a division after all.
    expect(normalizeInput('/5', 2)).toBe('÷ 5')
    expect(normalizeInput('/ 5', 3)).toBe('÷ 5')
  })

  it('turns a / typed right after the prepended `lineN ÷ ` into a // note', () => {
    // `/` on an empty line below a result is rewritten by operator-prepend to
    // `line1 ÷ `. A second `/` straight after it means a note was wanted.
    expect(normalizeInput('2 + 3\nline1 ÷ /', 15)).toBe('2 + 3\n//')
    expect(normalizeInput('2 + 3\n  line1 ÷ /', 17)).toBe('2 + 3\n  //')
    // Only at the caret, and only for exactly that shape.
    expect(normalizeInput('2 + 3\nline1 ÷ /')).toBe('2 + 3\nline1 ÷ ÷')
    expect(normalizeInput('2 + 3\nline1 ÷ 4 /', 17)).toBe('2 + 3\nline1 ÷ 4 ÷')
    expect(normalizeInput('rate ÷ /', 8)).toBe('rate ÷ ÷')
  })

  it('inserts inline thousands separators on integer groups', () => {
    expect(normalizeInput('1234567 + 2')).toBe('1,234,567 + 2')
    expect(normalizeInput('2059.96')).toBe('2,059.96')
    expect(normalizeInput('1400')).toBe('1,400')
  })

  it('never groups fractional digits (old wart: 3.14159 -> 3.14,159)', () => {
    expect(normalizeInput('3.14159')).toBe('3.14159')
  })

  it('never groups the year of a month-name date', () => {
    expect(normalizeInput('start = Oct 12 2026')).toBe('start = Oct 12 2026')
    expect(normalizeInput('Oct 12 2026', 11)).toBe('Oct 12 2026')
    expect(normalizeInput('October 12, 2026')).toBe('October 12, 2026')
    expect(normalizeInput('Sept. 3rd, 1999')).toBe('Sept. 3rd, 1999')
    expect(normalizeInput('12 Oct 2026')).toBe('12 Oct 2026')
    expect(normalizeInput('may 2026')).toBe('may 2026')
    // The date is shielded as a whole; the arithmetic around it still expands.
    expect(normalizeInput('Dec 1 2026-Oct 12 2026')).toBe('Dec 1 2026 − Oct 12 2026')
    expect(normalizeInput('due = Nov 23 2026+14')).toBe('due = Nov 23 2026 + 14')
    // Everything that is not a year in a date is still grouped.
    expect(normalizeInput('x = 2026')).toBe('x = 2,026')
    expect(normalizeInput('Oct 12 20265')).toBe('Oct 12 20,265')
    expect(normalizeInput('octopus 2026')).toBe('octopus 2,026')
    expect(normalizeInput('Oct 12 2026 + 1500')).toBe('Oct 12 2026 + 1,500')
  })

  it('is idempotent (retyping does not compound)', () => {
    const once = normalizeInput('4*5+1234567')
    expect(normalizeInput(once)).toBe(once)
  })

  it('protects date literals from spacing, ÷, and thousands', () => {
    expect(normalizeInput('days until 12/1/2026')).toBe('days until 12/1/2026')
    expect(normalizeInput('2026-12-01 - 5')).toBe('2026-12-01 − 5')
  })

  it('protects quoted strings and URLs', () => {
    expect(normalizeInput('date("2026-12-01") + 1')).toBe('date("2026-12-01") + 1')
    expect(normalizeInput('see https://example.com/a/b')).toBe('see https://example.com/a/b')
  })

  it('leaves heading and comment lines untouched', () => {
    expect(normalizeInput('# 4*5 Title')).toBe('# 4*5 Title')
    expect(normalizeInput('// 4*5 note')).toBe('// 4*5 note')
  })
})

describe('deriveSheetTitle (first-`#`-line rename)', () => {
  it('names the sheet from the first # line', () => {
    expect(deriveSheetTitle('# Trip budget\n92k')).toBe('Trip budget')
  })

  it('ignores ## sections as names', () => {
    expect(deriveSheetTitle('## Fuel\n# Real Name')).toBe('Real Name')
    expect(deriveSheetTitle('## Only a section')).toBeNull()
  })

  it('falls back to null with no # line or an empty title', () => {
    expect(deriveSheetTitle('92k + 3')).toBeNull()
    expect(deriveSheetTitle('#   ')).toBeNull()
  })
})

describe('sheetNameFor (the name a sheet carries for its text)', () => {
  it('is the # title, and Untitled once the # line is gone', () => {
    expect(sheetNameFor('# Trip budget\n92k')).toBe('Trip budget')
    expect(sheetNameFor('92k')).toBe('Untitled')
    expect(sheetNameFor('')).toBe('Untitled')
    expect(sheetNameFor('## Only a section\n5')).toBe('Untitled')
    expect(sheetNameFor('#   ')).toBe('Untitled')
  })
})

describe('caretPosition (custom caret math)', () => {
  it('derives (line, col) from a caret offset', () => {
    expect(caretPosition('ab\ncdef', 0)).toEqual({ line: 0, col: 0 })
    expect(caretPosition('ab\ncdef', 2)).toEqual({ line: 0, col: 2 })
    expect(caretPosition('ab\ncdef', 3)).toEqual({ line: 1, col: 0 })
    expect(caretPosition('ab\ncdef', 7)).toEqual({ line: 1, col: 4 })
  })

  it('clamps past-the-end offsets to the last line end', () => {
    expect(caretPosition('ab\ncd', 99)).toEqual({ line: 1, col: 2 })
  })
})

describe('copyTextForResult (value-cell copy payload)', () => {
  it('copies display + unit as one string', () => {
    expect(copyTextForResult({ line: 1, raw: '48 in to cm', type: 'calc', display: '121.92', unit: 'cm' })).toBe(
      '121.92 cm',
    )
    expect(copyTextForResult({ line: 1, raw: '2 + 3', type: 'calc', display: '5' })).toBe('5')
    // A percent copies as written, with no space before the sign
    expect(
      copyTextForResult({ line: 1, raw: 'vat = 20%', type: 'calc', display: '20', unit: '%', kind: 'percent' }),
    ).toBe('20%')
  })

  it('copyTextForResult: section heading copies its unit total; error copies the reason', () => {
    // The engine's `subtotal` adds raw base-unit values, so it is never what
    // the row shows or copies. Every subtotal below differs from the total.
    expect(
      copyTextForResult(
        { line: 5, raw: '## Materials', type: 'heading', subtotal: 1234.5 },
        { sectionTotals: [{ unit: 'USD', sum: 9712, count: 4 }] },
      ),
    ).toBe('9,712.00 USD')
    expect(
      copyTextForResult(
        { line: 2, raw: '## Lumber', type: 'heading', subtotal: 1.2192 },
        { sectionTotals: [{ unit: 'in', sum: 48, count: 1 }] },
      ),
    ).toBe('48 in')
    expect(
      copyTextForResult(
        { line: 2, raw: '## Counts', type: 'heading', subtotal: 7 },
        { sectionTotals: [{ unit: null, sum: 1234.5, count: 2 }] },
      ),
    ).toBe('1,234.5')
    // An error copies the plain reason shown in the cell, not the engine text.
    expect(
      copyTextForResult({
        line: 1,
        raw: 'trip = fuel_rate × 2',
        type: 'calc',
        error: 'undefined variable: fuel_rate',
        errorShort: 'undef fuel_rate',
      }),
    ).toBe('fuel_rate is not defined')
  })

  it('copies nothing for a # title, an empty or mixed-unit section, or a pending line', () => {
    expect(copyTextForResult({ line: 1, raw: '# T', type: 'heading', subtotal: 12 })).toBe('')
    expect(copyTextForResult({ line: 2, raw: '## S', type: 'heading', subtotal: 12 })).toBe('')
    expect(
      copyTextForResult(
        { line: 2, raw: '## S', type: 'heading', subtotal: 12 },
        {
          sectionTotals: [
            { unit: 'USD', sum: 10, count: 1 },
            { unit: 'in', sum: 2, count: 1 },
          ],
        },
      ),
    ).toBe('')
    expect(
      copyTextForResult(
        { line: 1, raw: 'total = re', type: 'calc', error: 'undefined variable: re' },
        { pending: true },
      ),
    ).toBe('')
  })

  it('copies nothing for comment/label/empty/undefined results', () => {
    expect(copyTextForResult({ line: 1, raw: '// c', type: 'comment' })).toBe('')
    expect(copyTextForResult({ line: 1, raw: 'lbl:', type: 'label' })).toBe('')
    expect(copyTextForResult({ line: 1, raw: '', type: 'empty' })).toBe('')
    expect(copyTextForResult(undefined)).toBe('')
  })
})
