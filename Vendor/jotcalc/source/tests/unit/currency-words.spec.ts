import { afterEach, beforeEach, describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { currencyRates } from '../../src/modules/engine/currencyRates'
import { sheetUsesRates } from '../../src/lib/summary'
import { resolveUnit } from '../../src/modules/engine/units'

// Rates are stubbed, never fetched. Fiat is units per USD, crypto and commodities USD per unit.
describe('currency words, names and signs', () => {
  const saved = { ...currencyRates }

  beforeEach(() => {
    Object.assign(currencyRates, {
      USD: 1, EUR: 0.5, GBP: 0.8, JPY: 160, CAD: 2, AUD: 4,
      BTC: 60_000, ETH: 3_000, SOL: 200, XRP: 2, DOGE: 0.25, GOLD: 2_000, SILVER: 25,
    })
  })

  afterEach(() => {
    Object.assign(currencyRates, saved)
  })

  const one = (line: string) => evaluateDocument([line]).lines[0]

  describe('a line that is only a coin or currency shows what one is worth in USD', () => {
    it.each([
      ['BTC', '60,000.00'],
      ['btc', '60,000.00'],
      ['Btc', '60,000.00'],
      ['bitcoin', '60,000.00'],
      ['Bitcoin', '60,000.00'],
      ['ETH', '3,000.00'],
      ['eth', '3,000.00'],
      ['ether', '3,000.00'],
      ['ethereum', '3,000.00'],
      ['SOL', '200.00'],
      ['solana', '200.00'],
      ['xrp', '2.00'],
      ['ripple', '2.00'],
      ['DOGE', '0.25'],
      ['dogecoin', '0.25'],
      ['GOLD', '2,000.00'],
      ['silver', '25.00'],
      ['EUR', '2.00'],
      ['eur', '2.00'],
      ['euro', '2.00'],
      ['€', '2.00'],
      ['GBP', '1.25'],
      ['£', '1.25'],
      ['JPY', '0.0063'],
      ['yen', '0.0063'],
      ['¥', '0.0063'],
      ['CAD', '0.50'],
      ['aud', '0.25'],
      ['USD', '1.00'],
      ['usd', '1.00'],
      ['dollar', '1.00'],
      ['$', '1.00'],
    ])('%s shows %s USD', (line, display) => {
      const result = one(line)
      expect(result.error).toBeUndefined()
      expect(result.display).toBe(display)
      expect(result.unit).toBe('USD')
    })

    it('a name the sheet assigns is that name, not the coin', () => {
      const [, result] = evaluateDocument(['btc = 5', 'btc']).lines
      expect(result.display).toBe('5')
      expect(result.unit).toBeUndefined()
    })

    it('a coin assigned to a variable stays the coin', () => {
      const [, result] = evaluateDocument(['coin = BTC', 'coin * 2']).lines
      expect(result.unit).toBe('BTC')
      expect(result.display).toBe('2')
    })

    it('a bare coin inside arithmetic is one of it', () => {
      const result = one('2 * BTC')
      expect(result.unit).toBe('BTC')
      expect(result.display).toBe('2')
    })
  })

  describe('names and signs work wherever the code does', () => {
    it.each([
      ['1 bitcoin', 'BTC', '1'],
      ['2 Bitcoin', 'BTC', '2'],
      ['3 ether', 'ETH', '3'],
      ['5 euros', 'EUR', '5.00'],
      ['5 dollars', 'USD', '5.00'],
      ['100 yen', 'JPY', '100.00'],
      ['¥5', 'JPY', '5.00'],
      ['5¥', 'JPY', '5.00'],
      ['£5', 'GBP', '5.00'],
    ])('%s is %s', (line, unit, display) => {
      const result = one(line)
      expect(result.error).toBeUndefined()
      expect(result.unit).toBe(unit)
      expect(result.display).toBe(display)
    })

    it.each([
      ['1 BTC in dollars', 'USD', '60,000.00'],
      ['1 bitcoin to euros', 'EUR', '30,000.00'],
      ['2 btc in eur', 'EUR', '60,000.00'],
      ['1000 EUR in yen', 'JPY', '320,000.00'],
      ['bitcoin to usd', 'USD', '60,000.00'],
    ])('%s converts', (line, unit, display) => {
      const result = one(line)
      expect(result.error).toBeUndefined()
      expect(result.unit).toBe(unit)
      expect(result.display).toBe(display)
    })

    it('pound stays the unit of mass', () => {
      expect(one('1 pound').unit).toBe('lb')
    })
  })

  it('a sheet that names a coin in words loads rates', () => {
    expect(sheetUsesRates('1 bitcoin in usd')).toBe(true)
    expect(sheetUsesRates('ether')).toBe(true)
    expect(sheetUsesRates('2 + 2')).toBe(false)
  })
})

describe('units that read the same in any case', () => {
  it.each([
    ['5 MIN', 'min'], ['5 Min', 'min'], ['2 MONTH', 'months'], ['2 Months', 'months'],
    ['60 MPH', 'mph'], ['60 Mph', 'mph'], ['30 MPG', 'mpg'], ['10 LB', 'lb'], ['10 LBS', 'lb'],
    ['2 BAR', 'bar'], ['2 TBSP', 'tbsp'], ['8 BIT', 'bit'], ['8 BITS', 'bit'], ['5 MMHG', 'mmHg'],
  ])('%s is %s', (line, unit) => {
    const result = evaluateDocument([line]).lines[0]
    expect(result.error).toBeUndefined()
    expect(result.unit).toBe(unit)
  })

  it.each(['MM', 'ML', 'MG', 'MS', 'MBAR', 'MBIT', 'KBIT'])(
    '%s stays unresolved or refused: milli and mega, bit and byte are not guessed',
    (word) => {
      let resolved = null
      try {
        resolved = resolveUnit(word)
      } catch {
        resolved = null
      }
      expect(resolved).toBeNull()
    },
  )
})
