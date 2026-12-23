import { describe, expect, it } from 'vitest'
import { AMBIGUOUS, allUnits, declarations, isClockTime, isUnitWord, lexicon, partsKey, resolveUnit } from '../../src/modules/engine/units'

/**
 * Invariants of the unit table (design §11.2): every spelling names exactly
 * one unit, ambiguous spellings never resolve, and the editor's ink agrees
 * with the engine. The alias rows are literal (§7.4).
 */

describe('unit table invariants', () => {
  const { symbols, names } = lexicon()

  it('the table is not empty', () => {
    expect(allUnits().length).toBeGreaterThan(100)
    expect(symbols.length).toBeGreaterThan(200)
    expect(names.length).toBeGreaterThan(150)
  })

  it('1. every symbol and name resolves to exactly one key, and each spelling is listed once', () => {
    const seen = new Map<string, string>()
    for (const unit of allUnits()) {
      for (const spelling of [unit.key, unit.symbol]) {
        const resolved = resolveUnit(spelling)
        expect(resolved?.key, spelling).toBe(unit.key)
      }
    }
    for (const spelling of symbols) {
      const key = resolveUnit(spelling)?.key
      expect(key, spelling).toBeDefined()
      expect(seen.has(spelling), `duplicate symbol ${spelling}`).toBe(false)
      seen.set(spelling, key as string)
    }
    for (const name of names) {
      expect(resolveUnit(name)?.key, name).toBeDefined()
    }
    // Declared once, and resolving to the unit that declares it: no later row
    // or earlier symbol steals a spelling
    const declared = declarations()
    const spellings = declared.map((entry) => `${entry.as}:${entry.spelling}`)
    expect(new Set(spellings).size).toBe(spellings.length)
    for (const entry of declared) expect(resolveUnit(entry.spelling)?.key, entry.spelling).toBe(entry.key)
  })

  it('2. no ambiguous spelling resolves, and each names both readings', () => {
    const spellings = Object.keys(AMBIGUOUS)
    expect(spellings).toHaveLength(12)
    for (const spelling of spellings) {
      expect(() => resolveUnit(spelling)).toThrow(`Ambiguous unit: ${spelling} (`)
      expect(symbols.includes(spelling), spelling).toBe(false)
    }
  })

  it('3. the aliases of §7.4 resolve to the listed key', () => {
    const rows: Array<[spelling: string, key: string]> = [
      ['gb', 'GB'], ['mb', 'MB'], ['kb', 'kB'], ['KB', 'kB'], ['tb', 'TB'], ['pb', 'PB'],
      ['Kb', 'kbit'], ['Mb', 'Mb'], ['Mbit', 'Mb'], ['Gbit', 'Gb'], ['gib', 'GiB'], ['kib', 'KiB'],
      ['mbps', 'Mbps'], ['gbps', 'Gbps'], ['kbps', 'kbps'], ['Kbps', 'kbps'], ['tbps', 'Tbps'],
      ['MBps', 'MB/s'], ['KBps', 'kB/s'], ['Bps', 'B/s'],
      ['cal', 'kcal'], ['Cal', 'kcal'], ['calories', 'kcal'], ['food calories', 'kcal'],
      ['hours', 'h'], ['hr', 'h'], ['minutes', 'min'], ['mins', 'min'], ['sec', 's'], ['d', 'day'],
      ['days', 'day'], ['wk', 'week'], ['mo', 'month'], ['yr', 'year'], ['centuries', 'century'],
      ['metres', 'm'], ['meters', 'm'], ['mi', 'mi'], ['miles', 'mi'], ['inches', 'in'], ['feet', 'ft'],
      ['um', 'µm'], ['grams', 'g'], ['lbs', 'lb'], ['ounce', 'oz'], ['tonne', 't'], ['tons', 'ton'],
      ['fl oz', 'fl oz'], ['floz', 'fl oz'], ['l', 'L'], ['ml', 'mL'], ['cc', 'cm³'],
      ['m2', 'm²'], ['sqft', 'ft²'], ['sq ft', 'ft²'], ['square feet', 'ft²'], ['m3', 'm³'],
      ['kph', 'km/h'], ['kmh', 'km/h'], ['mi/h', 'mph'], ['mps', 'm/s'], ['kt', 'kn'], ['knots', 'kn'],
      ['C', 'degC'], ['°C', 'degC'], ['F', 'degF'], ['f', 'degF'], ['degF', 'degF'],
      ['fahrenheit', 'degF'], ['K', 'K'], ['kelvin', 'K'],
      ['j', 'J'], ['kj', 'kJ'], ['kwh', 'kWh'], ['btu', 'BTU'], ['°', 'deg'], ['degrees', 'deg'],
      ['kpa', 'kPa'], ['mmhg', 'mmHg'], ['hz', 'Hz'], ['mhz', 'MHz'], ['kmpl', 'km/L'], ['l100km', 'L/100km'],
    ]
    expect(rows).toHaveLength(83)
    for (const [spelling, key] of rows) expect(resolveUnit(spelling)?.key, spelling).toBe(key)
  })

  it('3b. case rules (§7.1-7.2): fold acceptance and its refusals', () => {
    const rows: Array<[spelling: string, key: string | null]> = [
      ['KM', 'km'], ['Km', 'km'], ['KG', 'kg'], ['kw', 'kW'], ['KW', 'kW'], ['KWH', 'kWh'], ['KPA', 'kPa'],
      ['MM', null], ['MS', null], ['Mi', null], ['mB', null], ['gB', null], ['k', null], ['M', null],
      ['G', null], ['w', null], ['fps', null], ['vw', null], ['small cal', null],
    ]
    for (const [spelling, key] of rows) expect(resolveUnit(spelling)?.key ?? null, spelling).toBe(key)
  })

  it('4. isUnitWord agrees with resolveUnit on every lexicon entry, and refuses non-units', () => {
    for (const spelling of [...symbols, ...names]) expect(isUnitWord(spelling), spelling).toBe(true)
    for (const spelling of Object.keys(AMBIGUOUS)) expect(isUnitWord(spelling), spelling).toBe(true)
    for (const word of ['rent', 'x', 'total', 'w', 'M', 'per', 'to']) expect(isUnitWord(word), word).toBe(false)
    for (const word of ['USD', 'eur', 'btc', '$', '€', '£']) expect(isUnitWord(word), word).toBe(true)
  })

  it('5. every parts map is unique', () => {
    const keys = allUnits()
      .filter((unit) => unit.parts)
      .map((unit) => partsKey(unit.parts as Record<string, number>))
    expect(keys.length).toBeGreaterThan(20)
    expect(new Set(keys).size).toBe(keys.length)
  })

  it('6. no unit is in both the calendar and the clock group', () => {
    const time = allUnits().filter((unit) => unit.kind === 'time')
    const calendar = time.filter((unit) => unit.calendar).map((unit) => unit.key)
    const clock = time.filter((unit) => isClockTime(unit)).map((unit) => unit.key)
    expect(calendar).toEqual(['month', 'year', 'decade', 'century'])
    expect(clock).toEqual(['ms', 's', 'min', 'h', 'day', 'week'])
  })
})
