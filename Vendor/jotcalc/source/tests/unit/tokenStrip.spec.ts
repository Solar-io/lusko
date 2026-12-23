import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { chipInsertion, stripTokens } from '../../src/lib/tokenStrip'
import { KITCHEN_LINES, LISBON_CONTENT } from './fixtures/sheets'

/**
 * The phone token strip (M4): the sheet's variables in document order, then
 * the distinct units of its results. Expected lists are written out by hand
 * from the fixture sheets.
 */

describe('stripTokens', () => {
  it('the Kitchen remodel sheet: its ten variables in document order (a line in error still names one), then USD once', () => {
    const results = evaluateDocument(KITCHEN_LINES).lines
    const tokens = stripTokens(KITCHEN_LINES, results)
    expect(tokens).toHaveLength(11)
    expect(tokens).toEqual([
      { kind: 'variable', text: 'start' },
      { kind: 'variable', text: 'cabinets' },
      { kind: 'variable', text: 'countertop' },
      { kind: 'variable', text: 'tile' },
      { kind: 'variable', text: 'hardware' },
      { kind: 'variable', text: 'demo' },
      { kind: 'variable', text: 'install' },
      { kind: 'variable', text: 'electrician' },
      { kind: 'variable', text: 'permit' },
      { kind: 'variable', text: 'disposal' },
      { kind: 'unit', text: 'USD' },
    ])
  })

  it('units come in the order they first appear, each once, and a line in error adds none', () => {
    const lines = ['a = 48 in', 'b = 6 × $2', 'c = 12 in', 'd = 3 km', 'e = foo km']
    const results = evaluateDocument(lines).lines
    expect(results).toHaveLength(5)
    expect(results[4].error).toBeTruthy()
    expect(stripTokens(lines, results).map((token) => `${token.kind}:${token.text}`)).toEqual([
      'variable:a',
      'variable:b',
      'variable:c',
      'variable:d',
      'variable:e',
      'unit:in',
      'unit:USD',
      'unit:km',
    ])
  })

  it('a currency sheet lists its names, then each currency its lines are in', () => {
    const lines = LISBON_CONTENT.split('\n')
    const tokens = stripTokens(lines, evaluateDocument(lines).lines)
    expect(tokens.filter((token) => token.kind === 'variable').map((token) => token.text)).toEqual([
      'nights',
      'travelers',
      'rate',
      'stay',
      'flights',
      'shared',
    ])
    expect(tokens.filter((token) => token.kind === 'unit').map((token) => token.text)).toEqual(['EUR', 'USD'])
  })

  it('before the first evaluation there are only the variables', () => {
    expect(stripTokens(['rent = 2150', 'rent × 12'], undefined)).toEqual([{ kind: 'variable', text: 'rent' }])
  })
})

describe('chipInsertion', () => {
  it('goes in as it is after a space, an operator, a bracket, or at the start of a line', () => {
    expect(chipInsertion('total = ', 'rent')).toBe('rent')
    expect(chipInsertion('rent ×', 'nights')).toBe('nights')
    expect(chipInsertion('round(', 'rent')).toBe('rent')
    expect(chipInsertion('rent\n', 'nights')).toBe('nights')
    expect(chipInsertion('', 'rent')).toBe('rent')
  })

  it('gets a space in front where it would run into a number, a word or a closing bracket', () => {
    expect(chipInsertion('5', 'USD')).toBe(' USD')
    expect(chipInsertion('stay in', 'USD')).toBe(' USD')
    expect(chipInsertion('(rent + 2)', 'km')).toBe(' km')
  })
})
