import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { describe, expect, it } from 'vitest'
import { describeError, isPendingLine } from '../../src/lib/errorWording'

describe('describeError (one case per row of the wording table)', () => {
  it('undefined variable: names it and underlines it', () => {
    expect(describeError('undefined variable: dumpster', 'disposal = dumpster × 2')).toEqual({
      reason: 'dumpster is not defined',
      nextStep: 'Give it a value on an earlier line, or replace it with a number.',
      token: 'dumpster',
    })
    // The colon-less shape the table also lists.
    expect(describeError('undefined variable rate', 'rate × 2').reason).toBe('rate is not defined')
  })

  it('line0 (a reference whose line was deleted) says so in plain words', () => {
    expect(describeError('undefined variable: line0', 'line0 × 2')).toEqual({
      reason: 'The line this referred to was deleted',
      nextStep: 'Replace line0 with another line number, a name or a number.',
      token: 'line0',
    })
  })

  it('N4: a reference to a line that has an error says the line failed, not that it is undefined', () => {
    const sheet = [
      { line: 1, type: 'heading' },
      { line: 2, type: 'calc', error: 'Incompatible units: kg to EUR' },
      { line: 3, type: 'calc', error: 'undefined variable: line2' },
    ]
    expect(describeError('undefined variable: line2', 'line2 × 2', sheet)).toEqual({
      reason: "Line 2 has an error, so this can't use it",
      nextStep: 'Fix line 2, or replace line2 with a number.',
      token: 'line2',
    })
  })

  it('N4: a reference to a line with no value, or past the end, says which', () => {
    const sheet = [
      { line: 1, type: 'comment' },
      { line: 2, type: 'calc', error: 'undefined variable: line1' },
      { line: 3, type: 'calc', error: 'undefined variable: line9' },
    ]
    expect(describeError('undefined variable: line1', 'line1 + 1', sheet)).toEqual({
      reason: "Line 1 has no value, so this can't use it",
      nextStep: 'Point line1 at a line that shows a value, or replace it with a number.',
      token: 'line1',
    })
    expect(describeError('undefined variable: line9', 'line9 + 1', sheet)).toEqual({
      reason: 'There is no line 9',
      nextStep: 'Replace line9 with the number of a line that shows a value.',
      token: 'line9',
    })
    // line0 keeps its own wording whatever the sheet holds.
    expect(describeError('undefined variable: line0', 'line0 × 2', sheet).reason).toBe(
      'The line this referred to was deleted',
    )
  })

  it('no exchange rate: names the currency', () => {
    expect(describeError('No exchange rate for EUR', 'rate = 138 EUR')).toEqual({
      reason: 'There is no exchange rate for EUR',
      nextStep: 'Refresh the exchange rates, or check the connection.',
      token: 'EUR',
    })
  })

  it('unknown unit: names the unit', () => {
    expect(describeError('Unknown unit furlong or cm', '3 furlong to cm')).toEqual({
      reason: 'furlong is not a unit JotCalc knows',
      nextStep: 'Check the spelling of the unit.',
      token: 'furlong',
    })
  })

  it('incompatible units', () => {
    expect(describeError('Incompatible units', '3 kg to cm')).toEqual({
      reason: "Those units can't be converted",
      nextStep: 'Convert between units of the same kind.',
      token: null,
    })
  })

  it('parse / unexpected / EOF', () => {
    const expected = {
      reason: "JotCalc can't read this line",
      nextStep:
        'Check for a missing number, operator or bracket, or start the line with // to make it a note.',
      token: null,
    }
    expect(describeError('parse error [1:7]: Expected EOF', '5 5')).toEqual(expected)
    expect(describeError('unexpected TEOF: EOF', '5 +')).toEqual(expected)
  })

  it('date arithmetic: a date plus a bare number', () => {
    expect(describeError('Date arithmetic: add days, weeks, months or years to a date', 'start + 6')).toEqual({
      reason: 'Add days, weeks, months or years to a date',
      nextStep: 'For example start + 6 weeks. To count the days between two dates, use diffDays(a, b).',
      token: null,
    })
  })

  it('percent arithmetic: an amount taken from a percent', () => {
    const [line] = evaluateDocument(['20% - 100']).lines
    expect(describeError(line.error ?? '', '20% - 100')).toEqual({
      reason: "A number can't be taken from a percent",
      nextStep: 'Put the amount first to take a percent off it, as in 100 - 20%.',
      token: null,
    })
  })

  it('a date with a short year (ADR-20260930-028), from the engine', () => {
    const [line] = evaluateDocument(['due = 12/25/202']).lines
    expect(line.error).toBe('Date with a short year: 12/25/202')
    expect(describeError(line.error ?? '', 'due = 12/25/202')).toEqual({
      reason: 'This looks like a date with a short year',
      nextStep: 'Write the year in full (12/25/2026), or put spaces around / to divide.',
      token: '12/25/202',
    })
  })

  it('anything else', () => {
    expect(describeError('Unable to evaluate line', 'what')).toEqual({
      reason: "JotCalc can't work this out",
      nextStep: 'Rewrite it as a calculation, or start the line with // to make it a note.',
      token: null,
    })
  })

  it('a name that is not on the line underlines the whole line instead', () => {
    expect(describeError('undefined variable: ghost', 'a + b').token).toBeNull()
  })
})

describe('isPendingLine (the line being typed never shows an error)', () => {
  const typing = { isCaretLine: true, editorFocused: true }

  it('any error on the caret line of a focused editor is pending, finished-looking or not', () => {
    const errors = [
      'unexpected TEOF: EOF',
      'parse error [1:22]: Expected )',
      'undefined variable: dumpster',
      'parse error [1:4]: Expected EOF',
      'Date with a short year: 12/25/20',
    ]
    expect(errors).toHaveLength(5)
    for (const error of errors) expect(isPendingLine({ ...typing, error })).toBe(true)
  })

  it('the same line is an error once the caret or the focus leaves it', () => {
    const error = 'parse error [1:4]: Expected EOF'
    expect(isPendingLine({ isCaretLine: false, editorFocused: true, error })).toBe(false)
    expect(isPendingLine({ isCaretLine: true, editorFocused: false, error })).toBe(false)
  })

  it('a line without an error is never pending', () => {
    expect(isPendingLine({ ...typing })).toBe(false)
    expect(isPendingLine({ ...typing, error: '' })).toBe(false)
  })
})

/**
 * Unit-aware math refusals (design §9): each line is evaluated, and the
 * engine's own message is worded. Rates are the built-in defaults.
 */
describe('describeError: unit-aware math (design §9)', () => {
  const rows: Array<[line: string, reason: string, nextStep: string, token: string | null]> = [
    ['5 kg + 3 m', 'kg and m measure different things', 'Add, subtract or compare measurements of one kind, such as km and m.', null],
    ['$25/h + $5', 'USD/h and USD measure different things', "A rate and an amount can't be added. Multiply the rate by a time first, as in $25/h × 40 h.", null],
    ['5 km + 500 m + 20', '20 has no unit, and this line uses km and m', 'Write the unit after 20, as in 20 km.', null],
    ['kg + m', 'kg needs a number in front of it', 'Write a number before the unit, as in 1 kg.', 'kg'],
    ['1 mw to W', 'mw could be mW (milliwatts) or MW (megawatts)', 'Write mW or MW: the case of the letters decides.', 'mw'],
    ['100 MBPS', 'MBPS could be Mbps (megabits per second) or MB/s (megabytes per second)', 'Write mbps or Mbps for megabits, or MB/s for megabytes.', 'MBPS'],
    ['10 M', 'M is not a unit JotCalc knows', 'For thousands, millions or billions, write the letter right after the number, as in 10M.', 'M'],
    ['$25 per lunch', 'per needs a unit after it', 'Write per followed by a unit, as in $25 per hour.', 'per'],
    ['5 widgets', 'widgets is not a unit JotCalc knows', 'Check the spelling of the unit.', 'widgets'],
    ['1 month + 3 days', 'A month has no fixed number of days', 'Convert months and years to each other, or work in days and hours. For an hourly figure from a salary, divide by the hours you mean, as in $60,000 / 2080 h.', null],
    ['$60,000/year to /h', 'A year has no fixed number of hours', 'Convert months and years to each other, or work in days and hours. For an hourly figure from a salary, divide by the hours you mean, as in $60,000 / 2080 h.', null],
    ['32F + 32F', 'Temperatures can only be converted, compared or moved by plain degrees', 'Convert with to (100 °F to C), or add plain degrees (100 °F + 5).', null],
    ['5 kg * 3 m', 'JotCalc has no unit for kg × m', 'Multiply or divide a measurement by a plain number, or combine units that make a known one (km / h, kW × h).', null],
    ['$5 * $3', "Two amounts of money can't be multiplied", 'Multiply an amount by a plain number, as in $5 × 3.', null],
    ['1 / $4', "A number can't be divided by an amount of money", 'Divide the amount instead ($4 / 2), or divide two amounts for a ratio ($100 / $4).', null],
    ['$30 × (1 h 30 min)', "JotCalc can't tell what period this amount is per", 'Write the rate, as in $30/h × t, or multiply by a typed time, as in $30 × 4 days.', null],
    ['$25/h / 2 h', 'JotCalc has no unit for USD/h / h', 'Money can be divided by a time to make a rate ($1,000 / 40 h) or by a measurement to make a price ($10 / 2.5 kg), and a rate or price multiplied by what it is per ($25/h × 40 h).', null],
    ['1 / 5 kg', "A number can't be divided by a measurement", 'Divide the measurement instead (10 kg / 2), or bracket the number first: (10 / 3) m.', null],
    ['5 to cm', '5 has no unit to convert to cm', 'Write its unit: 5 in to cm for inches, or just 5 cm.', null],
    ['5 km to m / 1000', 'A conversion has to end the line', 'Move it to the end, as in 5 km / 1000 to m.', null],
    ['sqrt(9 kg)', "sqrt can't take a measurement", 'Use the number without its unit, or convert the measurement first.', 'sqrt'],
    ['(3 m)^0.5', 'A measurement can only be squared or cubed', 'Use ^2 or ^3, or remove the unit.', null],
    ['5 kg 3 m', "kg and m can't be written side by side", 'Write measurements of one kind together (5 ft 3 in), or put + or × between them.', null],
    ['$25/h to week', "USD/h can't be converted to week", 'To change the period of a rate, write to /week.', null],
    ['5 kg to cm', "Those units can't be converted", 'Convert between units of the same kind.', null],
    ['0 kg ? 1 : 2', "A measurement can't be true or false", 'Compare it instead, as in x > 0 kg.', null],
  ]
  it('has every row', () => {
    expect(rows).toHaveLength(26)
  })
  it.each(rows)('%s', (line, reason, nextStep, token) => {
    const error = evaluateDocument([line]).lines[0].error
    expect(error).toBeDefined()
    expect(describeError(error as string, line)).toEqual({ reason, nextStep, token })
  })

  it('a rate placed in a sheet with a variable: $ before EUR', () => {
    const error = evaluateDocument(['rate = €50', '$rate']).lines[1].error as string
    expect(describeError(error, '$rate')).toEqual({
      reason: 'This amount is already in EUR',
      nextStep: 'Convert it instead, as in rate in USD.',
      token: null,
    })
  })

  it('the valueOf guard is worded too', () => {
    expect(describeError('Measurement used as a plain number', 'x').reason).toBe(
      'This uses a measurement where JotCalc needs a plain number',
    )
  })
})
