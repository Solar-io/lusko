import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { FUNCTION_CATALOG } from '../../src/lib/functionCatalog'

describe('function catalogue', () => {
  it('every catalogue example evaluates without an error', () => {
    expect(FUNCTION_CATALOG.length).toBeGreaterThan(10)
    expect(FUNCTION_CATALOG).toHaveLength(28)

    for (const entry of FUNCTION_CATALOG) {
      const [line] = evaluateDocument([entry.example]).lines
      expect(line.error, `${entry.name}: ${entry.example}`).toBeUndefined()
      expect(typeof line.value, entry.name).toBe('number')
      expect(Number.isFinite(line.value), entry.name).toBe(true)
      expect(line.display, entry.name).toBeTruthy()
      // The example really uses the function it documents.
      expect(entry.example.startsWith(`${entry.name}(`), entry.name).toBe(true)
      expect(entry.signature.startsWith(`${entry.name}(`), entry.name).toBe(true)
    }
  })

  it('spot-checks real results, so "evaluates" is not just "does not throw"', () => {
    const display = (name: string) => {
      const entry = FUNCTION_CATALOG.find((candidate) => candidate.name === name)
      expect(entry, name).toBeDefined()
      return evaluateDocument([entry?.example ?? '']).lines[0].display
    }
    expect(display('sqrt')).toBe('12')
    expect(display('pow')).toBe('256')
    expect(display('hypot')).toBe('5')
    expect(display('roundTo')).toBe('3.14')
    expect(display('diffDays')).toBe('358')
    expect(display('date')).toBe('Dec 25 2026')
    expect(display('log')).toBe('2')
    expect(display('ln')).toBe('2.302585')
  })

  it('names are unique', () => {
    const names = FUNCTION_CATALOG.map((entry) => entry.name)
    expect(new Set(names).size).toBe(names.length)
  })
})
