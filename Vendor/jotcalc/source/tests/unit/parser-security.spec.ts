import { afterEach, describe, expect, it } from 'vitest'
import { Parser } from 'expr-eval-fork'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

// Attack inputs from the expr-eval advisories (GHSA-8gw3-rxh4-v6jx prototype
// pollution, GHSA-jc85-fpwf-qm7x unrestricted function calls). The engine
// parses user-typed lines, so none of these may reach a real function or
// change Object.prototype.

const POLLUTION_KEY = 'jotcalcPolluted'

afterEach(() => {
  delete (Object.prototype as Record<string, unknown>)[POLLUTION_KEY]
  delete (globalThis as Record<string, unknown>)[POLLUTION_KEY]
})

function lineResult(line: string) {
  const out = evaluateDocument([line])
  return out.lines.find((l) => l.line === 1)
}

describe('parser advisories: attack inputs are rejected', () => {
  it('does not pollute Object.prototype via assignment or member access', () => {
    for (const attack of [
      `__proto__.${POLLUTION_KEY} = 1`,
      `constructor.prototype.${POLLUTION_KEY} = 1`,
      `x = {}; x.__proto__.${POLLUTION_KEY} = 1`,
      `(constructor.constructor).prototype.${POLLUTION_KEY} = 1`,
    ]) {
      lineResult(attack)
      expect(({} as Record<string, unknown>)[POLLUTION_KEY]).toBeUndefined()
    }
  })

  it('does not reach Function via constructor chains', () => {
    for (const attack of [
      `constructor.constructor("globalThis.${POLLUTION_KEY}=1")()`,
      `"".constructor.constructor("globalThis.${POLLUTION_KEY}=1")()`,
      `toString.constructor("globalThis.${POLLUTION_KEY}=1")()`,
    ]) {
      const res = lineResult(attack)
      expect(res?.value).toBeUndefined()
      expect((globalThis as Record<string, unknown>)[POLLUTION_KEY]).toBeUndefined()
    }
  })

  it('refuses reserved names with a clear message, not a crash', () => {
    for (const name of ['constructor', '__proto__', 'prototype', 'toString', 'valueOf', 'hasOwnProperty', 'isPrototypeOf']) {
      const assigned = evaluateDocument([`${name} = 5`]).lines[0]
      expect(assigned.error, name).toBe(`"${name}" is a reserved name and can't be used in a formula`)
      const read = evaluateDocument([`${name} + 1`]).lines[0]
      expect(read.error, name).toBe(`"${name}" is a reserved name and can't be used in a formula`)
      expect(read.value).toBeUndefined()
    }
  })

  it('refuses reserved names in member and bracket spellings', () => {
    for (const line of ['a = 1', 'x = a.constructor', 'x = a["__pro"+"to__"]', 'x = a["constructor"]', 'x = a.__proto__']) {
      if (line === 'a = 1') continue
      const res = evaluateDocument(['a = 1', line]).lines[1]
      expect(res.value, line).toBeUndefined()
    }
  })

  it('a reserved name on one line does not break its neighbours', () => {
    const out = evaluateDocument(['constructor = 5', 'a = 2', 'a * 3'])
    expect(out.lines[0].error).toContain('reserved name')
    expect(out.lines[2].value).toBe(6)
  })

  it('evaluation scope has no Object.prototype (resolved-name lookups cannot hit it)', () => {
    // Previously `toString` resolved to Object.prototype.toString through the scope chain
    const res = evaluateDocument(['toString']).lines[0]
    expect(res.value).toBeUndefined()
    expect(res.error).toBeDefined()
  })

  it('raw parser: refuses calling a function passed through the scope', () => {
    const parser = new Parser()
    let called = false
    const scope = {
      evil: () => {
        called = true
        return 1
      },
    } as unknown as Record<string, number>
    expect(() => parser.evaluate('evil()', scope)).toThrow()
    expect(called).toBe(false)
  })

  it('raw parser: refuses __proto__ and constructor member access', () => {
    const parser = new Parser()
    for (const expr of ['a.__proto__', 'a.constructor', 'a["__proto__"]', 'a["constructor"]']) {
      // Either rejected outright or resolved to undefined; never the real prototype.
      let value: unknown = 'not-run'
      try {
        value = parser.evaluate(expr, { a: {} } as unknown as Record<string, number>)
      } catch {
        value = undefined
      }
      expect(value, expr).toBeUndefined()
    }
    expect(() =>
      parser.evaluate('a["constructor"]("globalThis.x=1")()', { a: {} } as unknown as Record<string, number>),
    ).toThrow()
  })

  it('raw parser: __proto__ assignment does not pollute', () => {
    const parser = new Parser()
    try {
      parser.evaluate(`__proto__.${POLLUTION_KEY} = 1`, {})
    } catch {
      // rejection is fine; pollution is not
    }
    expect(({} as Record<string, unknown>)[POLLUTION_KEY]).toBeUndefined()
  })
})
