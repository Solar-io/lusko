import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import {
  completionOptionId,
  completionQuery,
  completions,
  definingNameOf,
  variableValues,
} from '../../src/lib/completion'
import { FUNCTION_CATALOG } from '../../src/lib/functionCatalog'

/**
 * The Focus artboard: on `(flights + shared + s` the popup lists VARIABLES
 * shared 640.00 USD, stay 828.00 EUR, then FUNCTIONS sqrt(x) square root,
 * sin(x) sine.
 */
const FOCUS_VARIABLES = [
  { name: 'nights', value: '6' },
  { name: 'travelers', value: '2' },
  { name: 'rate', value: '138.00 EUR' },
  { name: 'stay', value: '828.00 EUR' },
  { name: 'flights', value: '824.00 USD' },
  { name: 'shared', value: '640.00 USD' },
]

describe('completions', () => {
  it('fragment "s" offers shared and stay with their values, then sqrt and sin', () => {
    const items = completions('s', FOCUS_VARIABLES, FUNCTION_CATALOG, null)

    expect(items).toEqual([
      { kind: 'variable', name: 'shared', label: 'shared', detail: '640.00 USD', insert: 'shared' },
      { kind: 'variable', name: 'stay', label: 'stay', detail: '828.00 EUR', insert: 'stay' },
      { kind: 'function', name: 'sqrt', label: 'sqrt(x)', detail: 'square root', insert: 'sqrt(' },
      { kind: 'function', name: 'sin', label: 'sin(x)', detail: 'sine', insert: 'sin(' },
    ])
  })

  it('leaves out the variable being defined, an exact match, and everything for an empty fragment', () => {
    expect(completions('s', FOCUS_VARIABLES, [], 'stay').map((item) => item.name)).toEqual(['shared'])
    expect(completions('stay', FOCUS_VARIABLES, [], null)).toEqual([])
    expect(completions('', FOCUS_VARIABLES, FUNCTION_CATALOG, null)).toEqual([])
    // Prefix match is case-insensitive.
    expect(completions('SH', FOCUS_VARIABLES, [], null).map((item) => item.name)).toEqual(['shared'])
  })
})

describe('completionQuery', () => {
  it('finds the identifier fragment ending at the caret', () => {
    expect(completionQuery('(flights + shared + s', 21)).toEqual({ fragment: 's', start: 20 })
    expect(completionQuery('stay = ra', 9)).toEqual({ fragment: 'ra', start: 7 })
    expect(completionQuery('sq', 2)).toEqual({ fragment: 'sq', start: 0 })
  })

  it('no popup inside a comment, a heading, or straight after a digit', () => {
    expect(completionQuery('// shared s', 11)).toBeNull()
    expect(completionQuery('  // s', 6)).toBeNull()
    expect(completionQuery('## s', 4)).toBeNull()
    expect(completionQuery('# Lisbon', 8)).toBeNull()
    expect(completionQuery('12k', 3)).toBeNull()
    expect(completionQuery('today + 200d', 12)).toBeNull()
  })

  it('no popup with nothing typed, mid-word, or inside a quoted string', () => {
    expect(completionQuery('2 + ', 4)).toBeNull()
    expect(completionQuery('', 0)).toBeNull()
    expect(completionQuery('shared', 3)).toBeNull()
    expect(completionQuery('date("s', 7)).toBeNull()
  })
})

describe('variableValues', () => {
  it('lists assigned names in document order with the value the ledger shows', () => {
    const lines = evaluateDocument(['# Trip', 'nights = 6', 'shared = $640', 'broken = nope × 2', 'nights + 1']).lines
    expect(variableValues(lines)).toEqual([
      { name: 'nights', value: '6' },
      { name: 'shared', value: '640.00 USD' },
      { name: 'broken', value: null },
    ])
  })

  it('definingNameOf reads the assigned name', () => {
    expect(definingNameOf('stay = rate × nights')).toBe('stay')
    expect(definingNameOf('rate × nights')).toBeNull()
  })
})

describe('completionOptionId', () => {
  it('gives each suggestion of a list its own id, the same one the textarea points at', () => {
    expect(completionOptionId(':r3:', 0)).toBe(':r3:-option-0')
    expect(completionOptionId(':r3:', 2)).toBe(':r3:-option-2')
    expect(completionOptionId(':r4:', 2)).not.toBe(completionOptionId(':r3:', 2))
  })
})
