import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

describe('Unit Conversions', () => {
  describe('length', () => {
    it('converts mm to m', () => {
      const lines = ['1000mm to m', '500 mm in m']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1)
      expect(result.lines[1].value).toBeCloseTo(0.5)
    })

    it('converts km to miles', () => {
      const lines = ['5km to miles', '10 kilometer in mile']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(3.10686, 4)
      expect(result.lines[1].value).toBeCloseTo(6.21371, 4)
    })

    it('converts feet to meters', () => {
      const lines = ['10ft to m', '100 feet in meter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(3.048)
      expect(result.lines[1].value).toBeCloseTo(30.48)
    })

    it('converts inches to cm', () => {
      const lines = ['12in to cm', '24in in cm']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(30.48)
      expect(result.lines[1].value).toBeCloseTo(60.96)
    })

    it('converts yards to meters', () => {
      const lines = ['100yd to m', '10 yard in meter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(91.44)
      expect(result.lines[1].value).toBeCloseTo(9.144)
    })
  })

  describe('mass', () => {
    it('converts kg to lb', () => {
      const lines = ['1kg to lb', '10 kg in lbs']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(2.20462, 5)
      expect(result.lines[1].value).toBeCloseTo(22.0462, 4)
    })

    it('converts oz to g', () => {
      const lines = ['8oz to g', '16 oz in g']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(226.796, 3)
      expect(result.lines[1].value).toBeCloseTo(453.592, 3)
    })

    it('converts tonne to kg', () => {
      const lines = ['1tonne to kg', '2.5 tonne in kg']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1000)
      expect(result.lines[1].value).toBeCloseTo(2500)
    })

    it('converts stone to kg', () => {
      const lines = ['10stone to kg', '1 stone in kg']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(63.5029)
      expect(result.lines[1].value).toBeCloseTo(6.35029)
    })
  })

  describe('volume', () => {
    it('converts ml to l', () => {
      const lines = ['1000ml to l', '500 milliliter in liter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1)
      expect(result.lines[1].value).toBeCloseTo(0.5)
    })

    it('converts gallon to liters', () => {
      const lines = ['1gal to l', '5 gallon in liter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(3.78541)
      expect(result.lines[1].value).toBeCloseTo(18.9271, 4)
    })

    it('converts cups to ml', () => {
      const lines = ['1cup to ml', '2 cup in milliliter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(236.588)
      expect(result.lines[1].value).toBeCloseTo(473.176)
    })

    it('converts pints to liters', () => {
      const lines = ['1pt to l', '2 pint in liter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(0.473176)
      expect(result.lines[1].value).toBeCloseTo(0.946353, 5)
    })

    it('converts quarts to liters', () => {
      const lines = ['1qt to l', '4 quart in liter']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(0.946353, 6)
      expect(result.lines[1].value).toBeCloseTo(3.78541)
    })
  })

  describe('temperature', () => {
    // A reading stays in its own scale (ADR-20260930-021); glued K is still
    // the SI thousands suffix
    it('normalizes temperature units directly', () => {
      const lines = ['100C', '212F']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(100)
      expect(result.lines[0].unit).toBe('°C')
      expect(result.lines[1].value).toBe(212)
      expect(result.lines[1].unit).toBe('°F')
    })
  })

  describe('storage', () => {
    it('converts KB to MB', () => {
      const lines = ['1000kb to mb', '5000 kb in mb']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1)
      expect(result.lines[1].value).toBeCloseTo(5)
    })

    it('converts GiB to GB', () => {
      const lines = ['1gib to gb', '10 gib in gb']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1.07374, 5)
      expect(result.lines[1].value).toBeCloseTo(10.7374, 4)
    })

    it('converts TB to bytes', () => {
      const lines = ['1tb to byte', '2 tb in byte']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1e12)
      expect(result.lines[1].value).toBeCloseTo(2e12)
    })

    it('converts MB to KB', () => {
      const lines = ['1mb to kb', '5 mb in kb']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1000)
      expect(result.lines[1].value).toBeCloseTo(5000)
    })

    it('converts TiB to GiB', () => {
      const lines = ['1tib to gib', '2 tib in gib']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1024)
      expect(result.lines[1].value).toBeCloseTo(2048)
    })
  })

  describe('time', () => {
    it('converts hours to seconds', () => {
      const lines = ['1hr to sec', '2 hr in sec']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(3600)
      expect(result.lines[1].value).toBeCloseTo(7200)
    })

    it('converts days to hours', () => {
      const lines = ['1day to h', '7 day in hr']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(24)
      expect(result.lines[1].value).toBeCloseTo(168)
    })

    it('converts minutes to seconds', () => {
      const lines = ['1min to sec', '30 min in sec']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(60)
      expect(result.lines[1].value).toBeCloseTo(1800)
    })

    it('converts weeks to days', () => {
      const lines = ['1week to day', '4 week in day']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(7)
      expect(result.lines[1].value).toBeCloseTo(28)
    })

    // A year has no fixed number of days (ADR-20260930-020)
    it('refuses years to days; converts years to months', () => {
      const lines = ['1year to day', '2 year in day', '1year to month', '2 year in month']
      const result = evaluateDocument(lines)
      expect(result.lines[0].error).toBe('Calendar units: year and day')
      expect(result.lines[1].error).toBe('Calendar units: year and day')
      expect(result.lines[2].value).toBe(12)
      expect(result.lines[3].value).toBe(24)
    })
  })

  describe('area', () => {
    it('converts square meters to square feet', () => {
      const lines = ['1sqm to sqft', '10 sqm in sqft']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(10.7639, 4)
      expect(result.lines[1].value).toBeCloseTo(107.639, 3)
    })

    it('converts hectares to square meters', () => {
      const lines = ['1hectare to sqm', '5 hectare in sqm']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(10000)
      expect(result.lines[1].value).toBeCloseTo(50000)
    })

    it('converts acres to square meters', () => {
      const lines = ['1acre to sqm', '10 acre in sqm']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(4046.86, 2)
      expect(result.lines[1].value).toBeCloseTo(40468.6, 1)
    })
  })

  describe('speed', () => {
    it('converts mph to kph', () => {
      const lines = ['60mph to kph', '100 mph in kmh']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(96.5606, 4)
      expect(result.lines[1].value).toBeCloseTo(160.934, 3)
    })

    it('converts knots to mph', () => {
      const lines = ['10knot to mph', '100 knots in mph']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(11.5078, 4)
      expect(result.lines[1].value).toBeCloseTo(115.078, 3)
    })
  })

  describe('pressure', () => {
    it('converts bar to psi', () => {
      const lines = ['1bar to psi', '2 bar in psi']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(14.5038, 4)
      expect(result.lines[1].value).toBeCloseTo(29.0075, 4)
    })

    it('converts atm to kpa', () => {
      const lines = ['1atm to kpa', '2 atm in kpa']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(101.325)
      expect(result.lines[1].value).toBeCloseTo(202.65)
    })
  })

  describe('energy', () => {
    // `cal` is the food calorie, 4184 J (Solar-io, Q8)
    it('converts kJ to cal', () => {
      const lines = ['1kj to cal', '10 kj in cal']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(0.239006, 6)
      expect(result.lines[0].unit).toBe('kcal')
      expect(result.lines[1].value).toBeCloseTo(2.39006, 5)
    })

    it('converts kWh to J', () => {
      const lines = ['1kwh to j', '5 kwh in j']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(3_600_000)
      expect(result.lines[1].value).toBeCloseTo(18_000_000)
    })
  })

  describe('power', () => {
    it('converts kW to W', () => {
      // single-letter `w` is not watts; `W` is
      const lines = ['1kw to W', '5 kw in W']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(1000)
      expect(result.lines[1].value).toBeCloseTo(5000)
    })

    it('converts hp to kW', () => {
      const lines = ['1hp to kw', '10 hp in kw']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBeCloseTo(0.7457)
      expect(result.lines[1].value).toBeCloseTo(7.457)
    })
  })

  describe('direct unit normalization (without explicit conversion)', () => {
    it('normalizes km to meters in arithmetic', () => {
      const lines = ['5km', '10km + 5km']
      const result = evaluateDocument(lines)
      // value is the amount in the shown unit (ADR-20260930-018)
      expect(result.lines[0].value).toBe(5)
      expect(result.lines[1].value).toBe(15)
      expect(result.lines[1].unit).toBe('km')
    })

    it('normalizes lb to kg in arithmetic', () => {
      const lines = ['10lb', '20lb + 10lb']
      const result = evaluateDocument(lines)
      expect(result.lines[0].value).toBe(10)
      expect(result.lines[1].value).toBe(30)
      expect(result.lines[1].unit).toBe('lb')
    })

    it('normalizes GB to bytes', () => {
      const lines = ['1gb', '5gb + 2gb']
      const result = evaluateDocument(lines)
      // lowercase `gb` is gigabytes (Solar-io, Q1)
      expect(result.lines[0].value).toBe(1)
      expect(result.lines[0].unit).toBe('GB')
      expect(result.lines[1].value).toBe(7)
    })
  })

  describe('mixed unit operations', () => {
    it('handles mixed length units', () => {
      const lines = ['dist = 5km', 'extra = 500m', 'total = dist + extra']
      const result = evaluateDocument(lines)
      // the larger unit wins
      expect(result.lines.find(l => l.line === 3)?.value).toBe(5.5)
      expect(result.lines.find(l => l.line === 3)?.unit).toBe('km')
    })

    it('handles mixed mass units', () => {
      const lines = ['weight1 = 10lb', 'weight2 = 2kg', 'total = weight1 + weight2']
      const result = evaluateDocument(lines)
      const totalValue = result.lines.find(l => l.line === 3)?.value
      // 10lb = ~4.536kg, 2kg = 2kg, total ~6.536kg
      expect(totalValue).toBeCloseTo(6.53592, 5)
    })
  })
})
