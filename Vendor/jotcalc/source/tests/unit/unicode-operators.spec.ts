import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

describe('Unicode operator normalization', () => {
  function evalLine(expr: string): number | undefined {
    const result = evaluateDocument([expr])
    return result.lines.find((l) => l.line === 1)?.value
  }

  it('handles MINUS SIGN (U+2212) with SI suffix: 290k \u2212 265k', () => {
    expect(evalLine('290k \u2212 265k')).toBeCloseTo(25_000)
  })

  it('handles MULTIPLICATION SIGN (U+00D7) with SI suffix: 290k \u00D7 25%', () => {
    expect(evalLine('290k \u00D7 25%')).toBeCloseTo(72_500)
  })

  it('handles MINUS SIGN (U+2212) no space before number: 362.5k \u2212265k', () => {
    expect(evalLine('362.5k \u2212265k')).toBeCloseTo(97_500)
  })

  it('handles MULTIPLICATION SIGN (U+00D7) with comma number and leading decimal: 97,500 \u00D7 .6', () => {
    expect(evalLine('97,500 \u00D7 .6')).toBeCloseTo(58_500)
  })

  it('handles MINUS SIGN (U+2212): 435k \u2212 265k', () => {
    expect(evalLine('435k \u2212 265k')).toBeCloseTo(170_000)
  })

  it('handles MULTIPLICATION SIGN (U+00D7) with SI suffix: 170k \u00D7 .6', () => {
    expect(evalLine('170k \u00D7 .6')).toBeCloseTo(102_000)
  })

  it('handles DIVISION SIGN (U+00F7): 100 \u00F7 4', () => {
    expect(evalLine('100 \u00F7 4')).toBeCloseTo(25)
  })

  it('handles EN DASH (U+2013): 50 \u2013 20', () => {
    expect(evalLine('50 \u2013 20')).toBeCloseTo(30)
  })

  it('handles EM DASH (U+2014): 50 \u2014 20', () => {
    expect(evalLine('50 \u2014 20')).toBeCloseTo(30)
  })
})
