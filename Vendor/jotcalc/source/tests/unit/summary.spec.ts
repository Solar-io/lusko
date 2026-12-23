import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { buildingLines, deriveSummary, formatTotal, isValueLine, sheetUsesCoins, sheetUsesRates, summaryCaption } from '../../src/lib/summary'
import { rowValue } from '../../src/lib/rowValue'
import { selectionAverage, selectionStats } from '../../src/lib/selectionStats'
import { KITCHEN_LINES, LISBON_CONTENT } from './fixtures/sheets'

/**
 * Expected numbers are copied from the Main artboard's summary panel, not
 * computed here: TOTAL 15,152.00 USD, "8 values in 3 sections. 1 line
 * skipped.", Materials 64% 9,712.00, Labor 34% 5,100.00, Fees 2% 340.00.
 */

describe('deriveSummary', () => {
  it('one unit: total, 8 values, 3 sections, 1 skipped', () => {
    const lines = evaluateDocument(KITCHEN_LINES).lines
    expect(lines).toHaveLength(19)

    const summary = deriveSummary(lines, null)

    expect(summary.totals).toEqual([{ unit: 'USD', sum: 15152, count: 8 }])
    expect(summary.valueCount).toBe(8)
    expect(summary.sectionCount).toBe(3)
    expect(summary.skippedCount).toBe(1)
    expect(summary.sections).toEqual([
      { line: 5, name: 'Materials', totals: [{ unit: 'USD', sum: 9712, count: 4 }], share: 64 },
      { line: 11, name: 'Labor', totals: [{ unit: 'USD', sum: 5100, count: 3 }], share: 34 },
      { line: 16, name: 'Fees', totals: [{ unit: 'USD', sum: 340, count: 1 }], share: 2 },
    ])
    expect(summary.issues).toEqual([
      {
        line: 18,
        reason: 'dumpster is not defined',
        nextStep: 'Give it a value on an earlier line, or replace it with a number.',
      },
    ])
    expect(formatTotal(summary.totals[0], 'en-US')).toEqual({ number: '15,152.00', unit: 'USD' })

    // A line with an error is never a value, even if it somehow carries a number.
    expect(
      isValueLine({ line: 1, raw: '9 +', type: 'calc', error: 'unexpected TEOF: EOF', magnitude: 9 }),
    ).toBe(false)
    expect(
      deriveSummary(
        [{ line: 1, raw: '9 +', type: 'calc', error: 'unexpected TEOF: EOF', magnitude: 9 }],
        null,
      ).valueCount,
    ).toBe(0)
  })

  it('a unitless or other-unit line anywhere keeps every section share in the primary unit', () => {
    // QA: adding either line to the Kitchen remodel sheet blanked every bar.
    const withBoard = [...KITCHEN_LINES.slice(0, 14), 'board = 48 in to cm', ...KITCHEN_LINES.slice(14)]
    const withProduct = [...KITCHEN_LINES.slice(0, 3), 'x = 4 × 5', ...KITCHEN_LINES.slice(3)]
    const withBoth = [...withProduct.slice(0, 15), 'board = 48 in to cm', ...withProduct.slice(15)]
    const variants = [withBoard, withProduct, withBoth]
    expect(variants).toHaveLength(3)
    for (const variant of variants) {
      const summary = deriveSummary(evaluateDocument(variant).lines, null)
      expect(summary.totals[0]).toEqual({ unit: 'USD', sum: 15152, count: 8 })
      expect(summary.sections).toHaveLength(3)
      expect(summary.sections.map((section) => [section.name, section.share])).toEqual([
        ['Materials', 64],
        ['Labor', 34],
        ['Fees', 2],
      ])
    }
    // Labor holds the board, so it is the one section that mixes units.
    const labor = deriveSummary(evaluateDocument(withBoard).lines, null).sections[1]
    expect(labor.totals).toEqual([
      { unit: 'USD', sum: 5100, count: 3 },
      { unit: 'cm', sum: 121.92, count: 1 },
    ])
  })

  it('the primary unit is the one with the most values; a section without it has no share', () => {
    const lines = evaluateDocument(['## Cash', '$10', '$30', '## Wood', '4 ft', '## Both', '$60', '2 ft']).lines
    const summary = deriveSummary(lines, null)
    expect(summary.totals.map((total) => total.unit)).toEqual(['USD', 'ft'])
    // 40 / 100 and 60 / 100 in USD; Wood has no USD at all.
    expect(summary.sections.map((section) => section.share)).toEqual([40, null, 60])
    // A tie on count goes to the unit that appears first.
    const tie = deriveSummary(evaluateDocument(['## A', '3 ft', '## B', '$5', '1 ft', '$15']).lines, null)
    expect(tie.totals.map((total) => total.unit)).toEqual(['ft', 'USD'])
    expect(tie.sections.map((section) => section.share)).toEqual([75, 25])
  })

  it('mixed units are totalled separately; shares follow the primary unit', () => {
    const lines = evaluateDocument(['## Shelf', '48 in', '12 in', '$20', '## Trim', '30 in']).lines
    const summary = deriveSummary(lines, null)

    // Largest count first; inches are never converted to anything.
    expect(summary.totals).toEqual([
      { unit: 'in', sum: 90, count: 3 },
      { unit: 'USD', sum: 20, count: 1 },
    ])
    expect(summary.valueCount).toBe(4)
    expect(summary.sections).toHaveLength(2)
    expect(summary.sections[0].totals).toEqual([
      { unit: 'in', sum: 60, count: 2 },
      { unit: 'USD', sum: 20, count: 1 },
    ])
    // Deliberate change: shares are now taken in the primary unit (in: 60 / 90
    // and 30 / 90) instead of being dropped because the sheet mixes units.
    expect(summary.sections[0].share).toBe(67)
    expect(summary.sections[1].totals).toEqual([{ unit: 'in', sum: 30, count: 1 }])
    expect(summary.sections[1].share).toBe(33)
    expect(formatTotal(summary.totals[0], 'en-US')).toEqual({ number: '90', unit: 'in' })
  })

  it('the # title is not a section; duplicate section names stay separate', () => {
    const lines = evaluateDocument(['# Trip', '5', '## Food', '10', '## Food', '20']).lines
    const summary = deriveSummary(lines, null)

    // 5 sits before the first ## heading: in the total, in no section.
    expect(summary.totals).toEqual([{ unit: null, sum: 35, count: 3 }])
    expect(summary.sectionCount).toBe(2)
    expect(summary.sections).toEqual([
      { line: 3, name: 'Food', totals: [{ unit: null, sum: 10, count: 1 }], share: 29 },
      { line: 5, name: 'Food', totals: [{ unit: null, sum: 20, count: 1 }], share: 57 },
    ])
  })

  it('a pending line is neither an issue nor skipped', () => {
    const lines = evaluateDocument(['2 + 3', 'rent +', 'missing × 2']).lines
    expect(lines[1].error).toBeDefined()
    expect(lines[2].error).toBeDefined()

    const typing = deriveSummary(lines, 2)
    expect(typing.skippedCount).toBe(1)
    expect(typing.issues.map((issue) => issue.line)).toEqual([3])

    const settled = deriveSummary(lines, null)
    expect(settled.skippedCount).toBe(2)
    expect(settled.issues.map((issue) => issue.line)).toEqual([2, 3])
  })

  it('N4: the issue for a reference to a failed line says that line has an error', () => {
    const summary = deriveSummary(evaluateDocument(['# Trip', 'price = 5 kg in EUR', 'line2 × 2']).lines, null)
    expect(summary.issues).toEqual([
      { line: 2, reason: "Those units can't be converted", nextStep: 'Convert between units of the same kind.' },
      { line: 3, reason: "Line 2 has an error, so this can't use it", nextStep: 'Fix line 2, or replace line2 with a number.' },
    ])
  })

  it('a sheet that totals zero has no share (nothing to divide by)', () => {
    const summary = deriveSummary(evaluateDocument(['## A', '5', '## B', '0 - 5']).lines, null)
    expect(summary.totals).toEqual([{ unit: null, sum: 0, count: 2 }])
    expect(summary.sections.map((section) => section.share)).toEqual([null, null])
  })
})

describe('currency totals', () => {
  it('adds each currency in its own unit, with two decimals for all fiat', () => {
    const summary = deriveSummary(
      evaluateDocument(['138 EUR', '€12', '314 JPY', '100 JPY', '0.5 BTC']).lines,
      null,
    )
    const shown = summary.totals.map((total) => formatTotal(total, 'en-US'))
    expect(shown).toEqual([
      { number: '150.00', unit: 'EUR' },
      { number: '414.00', unit: 'JPY' },
      { number: '0.5', unit: 'BTC' },
    ])
  })
})

describe('summaryCaption', () => {
  it('reads "8 values in 3 sections. 1 line skipped." for the Kitchen remodel sheet', () => {
    expect(summaryCaption(deriveSummary(evaluateDocument(KITCHEN_LINES).lines, null))).toBe(
      '8 values in 3 sections. 1 line skipped.',
    )
  })

  it('singular counts, no sections, nothing skipped, and no values at all', () => {
    expect(summaryCaption(deriveSummary(evaluateDocument(['## Rent', '2150', 'oops +', 'x × 2']).lines, null))).toBe(
      '1 value in 1 section. 2 lines skipped.',
    )
    expect(summaryCaption(deriveSummary(evaluateDocument(['2 + 3', '4']).lines, null))).toBe('2 values.')
    expect(summaryCaption(deriveSummary(evaluateDocument(['# Notes', '// nothing yet']).lines, null))).toBe(
      'No values yet.',
    )
  })

  it('a sheet in mixed units says why it has more than one total', () => {
    const lines = evaluateDocument(['## Shelf', '48 in', '12 in', '$20', '## Trim', '30 in']).lines
    expect(summaryCaption(deriveSummary(lines, null))).toBe(
      '4 values in 2 sections. Units differ, so they are totalled separately.',
    )
  })
})

describe('sheetUsesRates', () => {
  it('sheetUsesRates is true for "0.5 BTC" and false for "$5"', () => {
    expect(sheetUsesRates('0.5 BTC')).toBe(true)
    expect(sheetUsesRates('$5')).toBe(false)
    // The Lisbon sheet converts EUR; the Kitchen remodel sheet only names dollars.
    expect(sheetUsesRates('rate = 138 EUR\nstay = rate × 6')).toBe(true)
    expect(sheetUsesRates(KITCHEN_LINES.join('\n'))).toBe(false)
    // Any case, as the engine reads it; a word inside another word is not one.
    expect(sheetUsesRates('stay in usd')).toBe(true)
    expect(sheetUsesRates('solar = 12')).toBe(false)
  })

  it('headings, notes and labels are not calculations', () => {
    expect(sheetUsesRates('# BTC savings\n// convert to EUR later\nEUR budget:\n5 + 5')).toBe(false)
    expect(sheetUsesRates('# BTC savings\n0.1 BTC')).toBe(true)
  })
})

describe('sheetUsesCoins', () => {
  it('is true for a coin by symbol or name, in any case', () => {
    expect(sheetUsesCoins('0.5 BTC')).toBe(true)
    expect(sheetUsesCoins('2 btc')).toBe(true)
    expect(sheetUsesCoins('1 bitcoin')).toBe(true)
    expect(sheetUsesCoins('3 eth in USD')).toBe(true)
    expect(sheetUsesCoins('10 dogecoin')).toBe(true)
    expect(sheetUsesCoins('5 SOL')).toBe(true)
  })

  it('is false for fiat-only and rate-free sheets', () => {
    expect(sheetUsesCoins('$5')).toBe(false)
    expect(sheetUsesCoins('138 EUR in USD')).toBe(false)
    expect(sheetUsesCoins('2 + 2')).toBe(false)
    expect(sheetUsesCoins('solar = 12')).toBe(false)
    expect(sheetUsesCoins('# BTC savings\n// 1 ETH\nBTC budget:\n5 EUR')).toBe(false)
  })
})

describe('percents and converted measurements in totals', () => {
  it('a percent is a rate, not a value: it is never counted or totalled', () => {
    const summary = deriveSummary(evaluateDocument(['## Order', 'vat = 20%', '$100 + vat', '$50']).lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 170, count: 2 }])
    expect(summary.valueCount).toBe(2)
    expect(summaryCaption(summary)).toBe('2 values in 1 section.')
  })

  it('converted weights total what their rows show (11.02 + 2.2 = 13.22 lb)', () => {
    const summary = deriveSummary(evaluateDocument(['5 kg to lb', '1 kg to lb']).lines, null)
    expect(summary.totals).toHaveLength(1)
    expect(summary.totals[0].unit).toBe('lb')
    expect(summary.totals[0].count).toBe(2)
    expect(formatTotal(summary.totals[0], 'en-US')).toEqual({ number: '13.22', unit: 'lb' })
  })
})

/**
 * A value line whose value a later line uses counts only through that later
 * line (supersedes ADR-20260930-016's "no TOTAL"). Every expected value is
 * written out by hand.
 */
describe('a line a later line uses counts only through that line', () => {
  const summarise = (source: string[]) => deriveSummary(evaluateDocument(source).lines, null)

  it('rent / food / total = rent + food: 2,100.00 USD, once', () => {
    const lines = evaluateDocument(['rent = $1,500', 'food = $600', 'total = rent + food']).lines
    expect(lines[2].display).toBe('2,100.00')
    const summary = deriveSummary(lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 2100, count: 1 }])
    expect(summary.valueCount).toBe(1)
    expect(summaryCaption(summary)).toBe('1 value.')
  })

  it('flights = $612 / food = $270 / total = flights + food: 882.00 USD once', () => {
    const summary = summarise(['flights = $612', 'food = $270', 'total = flights + food'])
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 882, count: 1 }])
  })

  it('price / tax = price × 8%: only the tax counts, 8.00 USD', () => {
    expect(summarise(['price = $100', 'tax = price × 8%']).totals).toEqual([{ unit: 'USD', sum: 8, count: 1 }])
  })

  it('dinner / tip = dinner*20%: 16.00 USD', () => {
    expect(summarise(['dinner = $80', 'tip = dinner*20%']).totals).toEqual([{ unit: 'USD', sum: 16, count: 1 }])
  })

  it('bill / each = bill / 3: 30.00 USD', () => {
    expect(summarise(['bill = $90', 'each = bill / 3']).totals).toEqual([{ unit: 'USD', sum: 30, count: 1 }])
  })

  it('nights = 6 / hotel = nights × €145: only 870.00 EUR counts', () => {
    expect(summarise(['nights = 6', 'hotel = nights × €145']).totals).toEqual([{ unit: 'EUR', sum: 870, count: 1 }])
  })

  it('rate = €145 / nights = 6 / stay = rate × nights: 870.00 EUR', () => {
    const summary = summarise(['rate = €145', 'nights = 6', 'stay = rate × nights'])
    expect(summary.totals).toEqual([{ unit: 'EUR', sum: 870, count: 1 }])
  })

  it('nights / hotel = nights * 100 / food = 50: unitless 350 over 2 values', () => {
    expect(summarise(['nights = 3', 'hotel = nights * 100', 'food = 50']).totals).toEqual([{ unit: null, sum: 350, count: 2 }])
  })

  it('lineN references: $1,500 / $600 / line1 + line2 is 2,100.00 USD once', () => {
    expect(summarise(['$1,500', '$600', 'line1 + line2']).totals).toEqual([{ unit: 'USD', sum: 2100, count: 1 }])
  })

  it('a use through a restatement reaches the original: stay = $300 / usd = stay in USD / x = usd * 2 is 600', () => {
    expect(summarise(['stay = $300', 'usd = stay in USD', 'x = usd * 2']).totals).toEqual([{ unit: 'USD', sum: 600, count: 1 }])
  })

  it('a restatement alone does not use its original', () => {
    expect(summarise(['stay = $300', 'usd = stay in USD']).totals).toEqual([{ unit: 'USD', sum: 300, count: 1 }])
  })

  it('the Lisbon trip: 828.00 EUR and 1,464.00 USD', () => {
    const summary = summarise(LISBON_CONTENT.split('\n'))
    expect(summary.totals).toEqual([
      { unit: 'USD', sum: 1464, count: 2 },
      { unit: 'EUR', sum: 828, count: 1 },
    ])
    expect(summary.valueCount).toBe(3)
  })

  it('## A rent, food / ## B total: A keeps no inputs, B holds the total; TOTAL 2,100.00 and shares 0% / 100%', () => {
    const lines = evaluateDocument(['## A', 'rent = $1,500', 'food = $600', '## B', 'total = rent + food']).lines
    const summary = deriveSummary(lines, null)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 2100, count: 1 }])
    expect(summary.sections).toEqual([
      { line: 1, name: 'A', totals: [], share: null },
      { line: 4, name: 'B', totals: [{ unit: 'USD', sum: 2100, count: 1 }], share: 100 },
    ])
    expect(rowValue(lines[0], { sectionTotals: summary.sections[0].totals })).toEqual({ kind: 'none' })
    expect(rowValue(lines[3], { sectionTotals: summary.sections[1].totals })).toEqual({
      kind: 'section',
      number: '2,100.00',
      unit: 'USD',
    })
  })

  it('a value used from another section counts in the later line\'s section', () => {
    const summary = summarise(['## Inputs', 'rent = $1,000', '## Year', 'yearly = rent × 12'])
    expect(summary.sections).toEqual([
      { line: 1, name: 'Inputs', totals: [], share: null },
      { line: 3, name: 'Year', totals: [{ unit: 'USD', sum: 12000, count: 1 }], share: 100 },
    ])
  })

  it('a consumer with an error uses nothing, so both inputs count while it is typed', () => {
    const lines = evaluateDocument(['rent = $1,500', 'food = $600', 'total = rent + food +']).lines
    expect(lines[2].error).toBeDefined()
    for (const pending of [3, null]) {
      const summary = deriveSummary(lines, pending)
      expect(summary.totals).toEqual([{ unit: 'USD', sum: 2100, count: 2 }])
    }
  })

  it('a reassigned name: a = $5 / b = a × 2 / a = $7 counts b and the later a, 17.00 USD', () => {
    expect(summarise(['a = $5', 'b = a × 2', 'a = $7']).totals).toEqual([{ unit: 'USD', sum: 17, count: 2 }])
  })

  it('Solar-io\'s sheet: Test sub 89, section 2 46, test sub 3 23, TOTAL 158', () => {
    const source = [
      '#scratch', '', '', '## Test sub', '4 + 5', 'line5 × 5', 'line6 + 44', '',
      '## section 2', '44 + 2', '', '## test sub 3', '4 + 8', '8 + 3',
    ]
    const summary = summarise(source)
    expect(summary.totals).toEqual([{ unit: null, sum: 158, count: 4 }])
    expect(summary.sections).toEqual([
      { line: 4, name: 'Test sub', totals: [{ unit: null, sum: 89, count: 1 }], share: 56 },
      { line: 9, name: 'section 2', totals: [{ unit: null, sum: 46, count: 1 }], share: 29 },
      { line: 12, name: 'test sub 3', totals: [{ unit: null, sum: 23, count: 2 }], share: 15 },
    ])
  })
})

describe('a sheet of independent lines keeps its TOTAL', () => {
  const summarise = (source: string[]) => deriveSummary(evaluateDocument(source).lines, null)

  it('$1,500 / $600: 2,100.00 USD', () => {
    const summary = summarise(['$1,500', '$600'])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '2,100.00', unit: 'USD' })
    expect(summaryCaption(summary)).toBe('2 values.')
  })

  it('stay = €450 / stay in USD: 450.00 EUR', () => {
    const summary = summarise(['stay = €450', 'stay in USD'])
    expect(summary.totals).toEqual([{ unit: 'EUR', sum: 450, count: 1 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '450.00', unit: 'EUR' })
  })

  it('$100 + vat with vat = 20%: a percent line is not a value, so the TOTAL is 120.00 USD', () => {
    const summary = summarise(['vat = 20%', '$100 + vat'])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '120.00', unit: 'USD' })
  })

  it('a date line is not a value: start / start + 6 weeks / $50 totals 50.00 USD', () => {
    const summary = summarise(['start = 10/12/2026', 'start + 6 weeks', '$50'])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '50.00', unit: 'USD' })
  })

  it('max = $5 / other = max(1, 2): TOTAL 5.00 USD; other shows 2 with no currency', () => {
    const lines = evaluateDocument(['max = $5', 'other = max(1, 2)']).lines
    expect(lines[1].display).toBe('2')
    expect(lines[1].unit).toBeUndefined()
    const summary = deriveSummary(lines, null)
    // `other` is a unitless number in a sheet with units, so 5.00 USD is the TOTAL
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 5, count: 1 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '5.00', unit: 'USD' })
  })

  it('only whole identifiers match: rates × 2 builds on rates, but rate is not named', () => {
    expect(buildingLines(evaluateDocument(['rate = $5', 'rates = $7', 'rates × 2']).lines, new Set(['rate', 'rates']))).toEqual(new Set([3]))
    expect(buildingLines(evaluateDocument(['rate = $5', 'rates = $7']).lines, new Set(['rate', 'rates']))).toEqual(new Set())
  })

  it('the Kitchen remodel is unchanged: 15,152.00 USD, 8 values in 3 sections', () => {
    const summary = summarise(KITCHEN_LINES)
    expect(summary.totals).toEqual([{ unit: 'USD', sum: 15152, count: 8 }])
    expect(summaryCaption(summary)).toBe('8 values in 3 sections. 1 line skipped.')
    expect(summary.sections.map((section) => section.share)).toEqual([64, 34, 2])
  })

  it('three $10 / 3 rows total 9.99 USD', () => {
    const summary = summarise(['$10 / 3', '$10 / 3', '$10 / 3'])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '9.99', unit: 'USD' })
  })
})

/** ADR-20260930-017, "Add the cents shown" */
describe('fiat totals add the cents the rows show', () => {
  it('three rows of $10 / 3 (3.33 each) total 9.99 USD, not 10.00', () => {
    const lines = evaluateDocument(['$10 / 3', '$10 / 3', '$10 / 3']).lines
    expect(lines.map((line) => line.display)).toEqual(['3.33', '3.33', '3.33'])
    const summary = deriveSummary(lines, null)
    expect(summary.totals).toHaveLength(1)
    expect(summary.totals[0].count).toBe(3)
    expect(formatTotal(summary.totals[0])).toEqual({ number: '9.99', unit: 'USD' })
  })
})

describe('sub-cent fiat rows and totals reconcile', () => {
  it('1 JPY to USD shows 0.0064 USD and the total adds 0.0064, not 0.01', () => {
    const [row] = evaluateDocument(['1 JPY to USD']).lines
    expect(row.display).toBe('0.0064')
    expect(row.magnitude).toBe(0.0064)
    const summary = deriveSummary(evaluateDocument(['1 JPY to USD']).lines, null)
    expect(formatTotal(summary.totals[0], 'en-US')).toEqual({ number: '0.0064', unit: 'USD' })
  })
})

describe('totals group by unit identity (ADR-20260930-023)', () => {
  it('a unit after a number is not a reference to a variable of that name', () => {
    // `h = $20` / `other = 3 h`: `3 h` is three hours, so nothing is used
    const lines = evaluateDocument(['h = $20', 'other = 3 h', 'm = $50', 'trip = 100 km in m']).lines
    expect(buildingLines(lines, new Set(['h', 'other', 'm', 'trip']))).toEqual(new Set())
    const summary = deriveSummary(lines, null)
    expect(summary.totals.map((total) => formatTotal(total))).toEqual([
      { number: '70.00', unit: 'USD' },
      { number: '3 h', unit: null },
      { number: '100,000', unit: 'm' },
    ])
  })

  it('the variable itself is still a reference', () => {
    const lines = evaluateDocument(['h = $20', 'h * 2']).lines
    expect(buildingLines(lines, new Set(['h']))).toEqual(new Set([2]))
  })

  it('a time total is a composite; its sum is seconds', () => {
    const summary = deriveSummary(evaluateDocument(['30 min', '1 h', '45 s']).lines, null)
    expect(summary.totals).toEqual([{ unit: 'time', sum: 5445, count: 3 }])
    expect(formatTotal(summary.totals[0])).toEqual({ number: '1 h 30 min 45 s', unit: null })
  })

  it('a selection of times sums and averages through the composite', () => {
    const lines = evaluateDocument(['30 min', '1 h', '45 s']).lines
    const stats = selectionStats(lines, 0, 2)
    expect(stats.totals.map((total) => formatTotal(total))).toEqual([{ number: '1 h 30 min 45 s', unit: null }])
    const average = selectionAverage(stats) as number
    expect(formatTotal({ unit: 'time', sum: average, count: 1 })).toEqual({ number: '30 min 15 s', unit: null })
  })
})
