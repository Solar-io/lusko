import { describe, expect, it } from 'vitest'
import { evaluateDocument, formatNumber, splitAssignment } from '../../src/modules/engine/evaluate'
import { describeError } from '../../src/lib/errorWording'
import { assignedNames, deriveSummary, isRestatement } from '../../src/lib/summary'

/**
 * Silent wrong answers from docs/ENGINE_AUDIT_2026-09-30.md (#7, #8, #11,
 * #16, #19, D dates, division by zero). Every expectation is typed out by
 * hand: a refusal is fine, a confident wrong number is not.
 */
const one = (line: string) => evaluateDocument([line]).lines[0]
const sheet = (lines: string[]) => evaluateDocument(lines).lines

describe('function-argument commas (#7, ADR-20260930-011)', () => {
  it('a multi-argument call with no ", " and a d,ddd run is refused with both readings', () => {
    const line = one('max(100,200)')
    expect(line.value).toBeUndefined()
    expect(line.display).toBeUndefined()
    expect(line.error).toBe('Ambiguous comma: max(100, 200) or max(100200)')
    expect(one('min(500,250)').error).toBe('Ambiguous comma: min(500, 250) or min(500250)')
  })

  it('the readings are whole calls: max(1,000,2000) is max(1, 000, 2000) or max(1000, 2000)', () => {
    expect(one('max(1,000,2000)').error).toBe('Ambiguous comma: max(1, 000, 2000) or max(1000, 2000)')
    expect(one('max(1,000,2,000)').error).toBe('Ambiguous comma: max(1, 000, 2, 000) or max(1000, 2000)')
  })

  it('a comma that cannot group thousands separates arguments', () => {
    expect(one('max(1.5,200)').value).toBe(200)
    expect(one('max(0,500)').value).toBe(500)
    expect(one('max(1,2)').value).toBe(2)
    expect(one('roundTo(3.14159,2)').value).toBe(3.14)
  })

  it('a one-argument function reads every d,ddd comma as thousands', () => {
    expect(one('sqrt(4,096)').value).toBe(64)
    expect(one('sqrt(1,000)').display).toBe('31.622777')
    expect(one('round(1,000,000)').display).toBe('1,000,000')
    expect(one('abs(-2,500)').value).toBe(2500)
  })

  it('a call that writes ", " reads a comma between digits as thousands', () => {
    expect(one('max(10, 1,000)').value).toBe(1000)
    expect(one('max(1,000, 2,000)').value).toBe(2000)
    expect(one('max(1,234.5, 2)').value).toBe(1234.5)
    expect(one('max(1,000, 2)').value).toBe(1000)
  })

  it('in a ", " call a comma between digits that cannot group thousands is refused', () => {
    expect(one('max(10, 1,5)').error).toBe('Misplaced comma: max(10, 1, 5) or max(10, 15)')
    expect(one('max(12,45, 1)').error).toBe('Misplaced comma: max(12, 45, 1) or max(1245, 1)')
    expect(one('max(1,00, 5)').error).toBe('Misplaced comma: max(1, 00, 5) or max(100, 5)')
  })

  it('a misplaced comma is worded as one, not as "a comma before three digits"', () => {
    const line = one('max(12,45, 1)')
    expect(describeError(line.error ?? '', 'max(12,45, 1)')).toEqual({
      reason: "A comma between digits here can't be a thousands separator",
      nextStep: 'Write max(12, 45, 1) for separate numbers, or max(1245, 1) for one number.',
      token: null,
    })
  })

  it('spaced arguments still work', () => {
    expect(one('max(100, 200)').value).toBe(200)
    expect(one('max(1, 2, 3)').value).toBe(3)
  })

  it('plain brackets, percent words and $( ) are not calls: 1,000 is one thousand', () => {
    expect(one('1,000 + 1').value).toBe(1001)
    expect(one('(1,000) * 2').value).toBe(2000)
    expect(one('max((1,000), 5)').value).toBe(1000)
    expect(one('20% of (1,000 + 500)').value).toBe(300)
    expect(one('10% off (1,000)').value).toBe(900)
    expect(one('$(1,000)').display).toBe('1,000.00')
    expect(one('$1,234.56').display).toBe('1,234.56')
  })

  it('the error is worded with the two rewrites', () => {
    const line = one('max(100,200)')
    expect(describeError(line.error ?? '', 'max(100,200)')).toEqual({
      reason: 'A comma before three digits could be a separator or part of the number',
      nextStep: 'Write max(100, 200) to keep the numbers separate, or max(100200) if the comma groups thousands.',
      token: null,
    })
  })
})

describe('log is base 10, ln is natural (#8, ADR-20260930-012)', () => {
  it('log(100) is 2', () => {
    expect(one('log(100)').value).toBe(2)
    expect(one('log(1000)').display).toBe('3')
  })

  it('ln(100) is the natural log, 4.60517', () => {
    expect(one('ln(100)').display).toBe('4.60517')
  })

  it('log10 is unchanged', () => {
    expect(one('log10(100)').value).toBe(2)
  })
})

describe('a name means its assignment above the line, else the first below (#11, ADR-20260930-013)', () => {
  it('x = 5 / y = x + z / x = 100 / z = 1 gives y = 6', () => {
    const lines = sheet(['x = 5', 'y = x + z', 'x = 100', 'z = 1'])
    expect(lines.map((line) => line.value)).toEqual([5, 6, 100, 1])
  })

  it('a forward reference reads the first assignment below, not the last', () => {
    const lines = sheet(['total = a', 'a = 1', 'a = 2'])
    expect(lines.map((line) => line.value)).toEqual([1, 1, 2])
  })

  it('a line after a reassignment reads the new value', () => {
    const lines = sheet(['x = 5', 'a = x * 2', 'x = 100', 'b = x * 2'])
    expect(lines.map((line) => line.value)).toEqual([5, 10, 100, 200])
  })

  it('x = x + 1 reads the assignment above it', () => {
    const lines = sheet(['x = 5', 'x = x + 1', 'y = x'])
    expect(lines.map((line) => line.value)).toEqual([5, 6, 6])
  })

  it('lineN is unaffected (one line, one value)', () => {
    const lines = sheet(['line3 * 2', 'x = 1', '21'])
    expect(lines.map((line) => line.value)).toEqual([42, 1, 21])
  })

  it('a currency variable reassigned keeps its currency per line', () => {
    const lines = sheet(['a = €10', 'b = a * 2', 'a = $50', 'c = a * 2'])
    expect(lines[1].display).toBe('20.00')
    expect(lines[1].unit).toBe('EUR')
    expect(lines[3].display).toBe('100.00')
    expect(lines[3].unit).toBe('USD')
  })

  it('a variable whose assignment above failed is not read from another assignment', () => {
    const lines = sheet(['x = nope', 'y = x', 'x = 3'])
    expect(lines[1].value).toBeUndefined()
    expect(lines[1].error).toBe('Line 1 has an error, so x has no value')
    expect(lines[2].value).toBe(3)
  })

  it('a name whose assignment failed names the failing line, not "not defined"', () => {
    const reassigned = sheet(['x = 5', 'x = 10 / 0', 'x + 1'])
    expect(reassigned[2].error).toBe('Line 2 has an error, so x has no value')
    expect(describeError(reassigned[2].error ?? '', 'x + 1')).toEqual({
      reason: "Line 2 has an error, so this can't use x",
      nextStep: 'Fix line 2, or replace x with a number.',
      token: 'x',
    })
    expect(sheet(['bad = 10 / 0', 'bad + 1'])[1].error).toBe('Line 1 has an error, so bad has no value')
    // A chain names the nearest failing line
    expect(sheet(['a = 1 / 0', 'b = a', 'b * 2'])[2].error).toBe('Line 2 has an error, so b has no value')
    // A name never assigned is still "not defined"
    expect(sheet(['nobody + 1'])[0].error).toBe('undefined variable: nobody')
  })
})

describe('==, !=, <= and >= are not assignments (ADR-20260930-013)', () => {
  it('a = 1 / a == 1 / a gives 1 on the last line', () => {
    const lines = sheet(['a = 1', 'a == 1', 'a'])
    expect(lines.map((line) => line.display)).toEqual(['1', '1', '1'])
    expect(lines[2].value).toBe(1)
  })

  it('splitAssignment reads only a lone =', () => {
    expect(splitAssignment('a = 1')).toEqual({ name: 'a', expr: ' 1' })
    expect(splitAssignment('a == 1')).toBeNull()
    expect(splitAssignment('a != 1')).toBeNull()
    expect(splitAssignment('a <= 1')).toBeNull()
    expect(splitAssignment('a >= 1')).toBeNull()
    expect(splitAssignment('ok = a == 1')).toEqual({ name: 'ok', expr: ' a == 1' })
  })

  it('comparisons do not reassign, so later lines keep the value', () => {
    const lines = sheet(['a = 4', 'a >= 3', 'a <= 3', 'a != 4', 'a * 2'])
    expect(lines.map((line) => line.display)).toEqual(['4', '1', '0', '0', '8'])
  })

  it('the summary does not treat a comparison as an assignment', () => {
    const lines = evaluateDocument(['a = $1', 'a == 1', 'b = $5']).lines
    expect([...assignedNames(lines)].sort()).toEqual(['a', 'b'])
    // A name only compared is not assigned
    expect([...assignedNames(evaluateDocument(['c == 1', 'b = $5']).lines)]).toEqual(['b'])
    expect(isRestatement(lines[1], assignedNames(lines))).toBe(false)
  })
})

describe('currency prefix symbols keep their amount one operand (ADR-20260930-014)', () => {
  it('$10 / $5 is 2 with no currency; 100 / $4 and 2^$3 are refused (ADR-20260930-022)', () => {
    expect(one('$10 / $5').display).toBe('2')
    expect(one('$10 / $5').unit).toBeUndefined()
    expect(one('100 / $4').error).toBe('Money arithmetic: number / USD')
    expect(one('2^$3').error).toBe('Unit power: number^USD')
    expect(one('$60 / $20 * 100').display).toBe('300')
    expect(one('$60 / $20 * 100').unit).toBeUndefined()
  })

  it('$10 / $0 is a division by zero', () => {
    expect(one('$10 / $0').error).toBe("Can't divide by zero")
  })

  it('amounts, negatives, groups and names are unchanged', () => {
    expect(one('$1,000.50 + $1').display).toBe('1,001.50')
    expect(one('$-5 + $10').display).toBe('5.00')
    expect(one('$5k').display).toBe('5,000.00')
    expect(one('€(2 + 3) * 2').display).toBe('10.00')
    expect(sheet(['rate = 4', '$rate * 2'])[1].display).toBe('8.00')
    expect(one('€50 + $10').display).toBe('64.35')
  })
})

describe('scientific notation (#19)', () => {
  it('1e-7, 1.5e-5 and 2E3 evaluate', () => {
    expect(one('1e-7').display).toBe('0.0000001')
    expect(one('1.5e-5').display).toBe('0.000015')
    expect(one('2E3').value).toBe(2000)
    expect(one('2.5E+3').value).toBe(2500)
  })

  it('a conversion reads the whole number, exponent included', () => {
    expect(one('1.5e-5 km in m').display).toBe('0.015')
    expect(one('1.5e-5 km in m').unit).toBe('m')
    expect(one('2e-3 km in m').display).toBe('2')
  })

  it('below 1e-9 a value shows in scientific notation', () => {
    expect(one('1e-300').display).toBe('1e-300')
    expect(one('1.234e-10').display).toBe('1.234e-10')
    expect(formatNumber(-2.5e-12)).toBe('-2.5e-12')
    // 1e-9 itself is still written out
    expect(one('1e-9').display).toBe('0.000000001')
  })
})

describe('a prose line with a date in it (D)', () => {
  it('note (QA 2026-09-30) is a line JotCalc can\'t read, not date arithmetic', () => {
    const line = one('note (QA 2026-09-30)')
    expect(line.error).toBe('parse error: not a calculation')
    expect(describeError(line.error ?? '', 'note (QA 2026-09-30)').reason).toBe("JotCalc can't read this line")
  })

  it('real date misuse keeps the date wording', () => {
    expect(sheet(['start = 2026-12-25', 'start + 6'])[1].error).toBe(
      'Date arithmetic: add days, weeks, months or years to a date',
    )
    expect(sheet(['start = 2026-12-25', 'start + gone'])[1].error).toBe('parse error: not a calculation')
  })
})

describe('a trailing dollar is dollars (#16, ADR-20260930-014)', () => {
  it('5$ and 5 $ are 5.00 USD', () => {
    for (const text of ['5$', '5 $']) {
      const line = one(text)
      expect(line.display, text).toBe('5.00')
      expect(line.unit, text).toBe('USD')
      expect(line.value, text).toBe(5)
    }
  })

  it('5$ + 1 is 6.00 USD', () => {
    expect(one('5$ + 1').display).toBe('6.00')
    expect(one('5$ + 1').unit).toBe('USD')
  })

  it('5$ is kept in the totals beside 10 EUR', () => {
    const summary = deriveSummary(evaluateDocument(['5$', '10 EUR']).lines, null)
    const units = summary.totals.map((total) => total.unit).sort()
    expect(units).toEqual(['EUR', 'USD'])
  })
})

describe('small values keep their digits (#19, ADR-20260930-014)', () => {
  it('1e-7 shows 0.0000001, not 0', () => {
    expect(one('1e-7').display).toBe('0.0000001')
  })

  it('0.000001234 keeps its significant digits', () => {
    expect(one('0.000001234').display).toBe('0.000001234')
  })

  it('0.0000005 BTC shows 0.0000005 BTC', () => {
    const line = one('0.0000005 BTC')
    expect(line.display).toBe('0.0000005')
    expect(line.unit).toBe('BTC')
  })

  it('1 JPY to USD shows 0.0064 USD with the default rates', () => {
    const line = one('1 JPY to USD')
    expect(line.display).toBe('0.0064')
    expect(line.unit).toBe('USD')
  })

  it('ordinary values do not change', () => {
    expect(one('1/3').display).toBe('0.333333')
    expect(one('10.5').display).toBe('10.5')
    expect(one('0.001234567').display).toBe('0.001235')
    expect(one('$0.10 + $0.20').display).toBe('0.30')
    expect(one('$1 / 3').display).toBe('0.33')
    expect(one('0').display).toBe('0')
  })
})

describe('dates that are not dates refuse (D, ADR-20260930-015)', () => {
  it('2/30/2026 and 2/29/2027 are errors, not a blank cell', () => {
    expect(one('2/30/2026').error).toBe('Invalid date: 2/30/2026')
    expect(one('2/29/2027').error).toBe('Invalid date: 2/29/2027')
    expect(one('2/29/2028').display).toBe('Feb 29 2028')
  })

  it('days until 2/30/2026 is an error, not NaN days', () => {
    const line = one('days until 2/30/2026')
    expect(line.value).toBeUndefined()
    expect(line.error).toBe('Invalid date: 2/30/2026')
  })

  it('a day-first date is refused as one, not divided', () => {
    expect(one('13/1/2026').error).toBe('Dates are month/day/year: 13/1/2026')
    expect(one('25/12/2026').error).toBe('Dates are month/day/year: 25/12/2026')
    expect(one('25/12/2026').value).toBeUndefined()
  })

  it('the day-first error is worded as "Dates are month/day/year"', () => {
    expect(describeError('Dates are month/day/year: 25/12/2026', '25/12/2026')).toEqual({
      reason: 'Dates are month/day/year',
      nextStep: "25/12/2026 is not a month/day/year date. Put the month first, or write the month's name, as in 25 Dec 2026.",
      token: '25/12/2026',
    })
    expect(describeError('Invalid date: 2/30/2026', '2/30/2026').reason).toBe('2/30/2026 is not a date on the calendar')
  })

  it('2026-12-25 is Dec 25 2026, not 1,989', () => {
    const line = one('2026-12-25')
    expect(line.kind).toBe('date')
    expect(line.display).toBe('Dec 25 2026')
  })

  it('2026-12-25 + 1 week is Jan 1 2027', () => {
    expect(one('2026-12-25 + 1 week').display).toBe('Jan 1 2027')
    expect(sheet(['d = 2026-12-25', 'd + 2 days'])[1].display).toBe('Dec 27 2026')
  })

  it('an impossible ISO date is an error', () => {
    expect(one('2026-02-30').error).toBe('Invalid date: 2026-02-30')
    expect(one('date("2026-02-30")').error).toBe('Invalid date: 2026-02-30')
  })

  it('ordinary division and subtraction are still arithmetic', () => {
    expect(one('10/2').value).toBe(5)
    expect(one('12/4/3').value).toBe(1)
    expect(one('2026 - 12').value).toBe(2014)
  })
})

describe('division by zero refuses (ADR-20260930-015)', () => {
  it('10 / 0 and 0 / 0 are errors, never ∞ or NaN', () => {
    for (const text of ['10 / 0', '0 / 0', '$10 / 0', '10 % 0', 'x / 0']) {
      const line = text === 'x / 0' ? sheet(['x = 4', text])[1] : one(text)
      expect(line.error, text).toBe("Can't divide by zero")
      expect(line.value, text).toBeUndefined()
      expect(line.display, text).toBeUndefined()
    }
  })

  it('other infinite results refuse too', () => {
    expect(one('2^5000').error).toBe('Not a finite number')
    expect(one('sqrt(-1)').error).toBe('Not a finite number')
  })

  it('the error is worded', () => {
    expect(describeError("Can't divide by zero", '10 / 0').reason).toBe("Can't divide by zero")
  })

  it('dividing by a non-zero number is unchanged', () => {
    expect(one('10 / 4').value).toBe(2.5)
    expect(one('10 % 3').value).toBe(1)
  })
})
