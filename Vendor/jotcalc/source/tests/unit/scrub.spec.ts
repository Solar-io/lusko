import { describe, expect, it } from 'vitest'
import { numberAt, numberTokens, replaceNumberAt } from '../../src/lib/scrub'

describe('numberTokens', () => {
  it('reads thousands separators and decimals as one number, never digits inside a name', () => {
    const tokens = numberTokens('item3 = 1,234.50 × line12 + 7')
    expect(tokens).toHaveLength(2)
    expect(tokens).toEqual([
      { start: 8, end: 16, text: '1,234.50', value: 1234.5 },
      { start: 28, end: 29, text: '7', value: 7 },
    ])
  })
})

describe('numberAt (the ⌘-click scrub target)', () => {
  it('a click on `rent = $2,150` scrubs 2,150, not the 2', () => {
    // Column 8 is just after the `2`, where the old first-match rule went wrong.
    for (const col of [0, 7, 8, 9, 12]) {
      expect(numberAt('rent = $2,150', col)).toEqual({ start: 8, end: 13, text: '2,150', value: 2150 })
    }
  })

  it('never scrubs the digit inside a name: `item3 = 40` scrubs 40', () => {
    expect(numberAt('item3 = 40', 2)).toEqual({ start: 8, end: 10, text: '40', value: 40 })
    expect(numberAt('item3 = 40', 5)).toEqual({ start: 8, end: 10, text: '40', value: 40 })
  })

  it('picks the number under the click, else the nearest one', () => {
    const line = 'demo = 2 × 8 × $65'
    expect(numberAt(line, 7)?.value).toBe(2)
    expect(numberAt(line, 12)?.value).toBe(8)
    expect(numberAt(line, 17)?.value).toBe(65)
    // Between `8` (ends at 12) and `$65` (starts at 16): 13 is nearer the 8.
    expect(numberAt(line, 13)?.value).toBe(8)
  })

  it('a line without a number has nothing to scrub', () => {
    expect(numberAt('total = line12 × rate', 3)).toBeNull()
    expect(numberAt('', 0)).toBeNull()
  })
})

describe('replaceNumberAt (writing the scrubbed value back)', () => {
  it('keeps the thousands separator and the currency symbol', () => {
    expect(replaceNumberAt('rent = $2,150', 8, 2151)).toBe('rent = $2,151')
    expect(replaceNumberAt('rent = $2,150', 8, 999)).toBe('rent = $999')
    expect(replaceNumberAt('x = 1,999', 4, 2000)).toBe('x = 2,000')
  })

  it('keeps the number of decimals and leaves the rest of the line alone', () => {
    expect(replaceNumberAt('hardware = 28 × $9.50', 17, 10.5)).toBe('hardware = 28 × $10.50')
    expect(replaceNumberAt('item3 = 40', 8, 41)).toBe('item3 = 41')
  })

  it('does nothing when no number starts there', () => {
    expect(replaceNumberAt('item3 = 40', 4, 41)).toBe('item3 = 40')
  })
})
