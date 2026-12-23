import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

/**
 * Per-line name resolution (ADR-20260930-013) must not make big sheets slow.
 * Before it, a 1000-line chain of forward references took tens of seconds
 * (one line resolved per pass, each copying the whole context). The limits
 * are generous so a busy machine passes (the suite runs in parallel); the old
 * code took 43 s, and without alternating passes the chain takes about 8 s.
 */
describe('evaluation time', () => {
  it('a 1000-line chain of forward references resolves in under 3 s', () => {
    const lines = Array.from({ length: 1000 }, (_, i) => (i === 999 ? 'v999 = 1' : `v${i} = v${i + 1} + 1`))
    const started = performance.now()
    const result = evaluateDocument(lines)
    const elapsed = performance.now() - started
    expect(result.lines[0].value).toBe(1000)
    expect(result.lines[998].value).toBe(2)
    expect(elapsed).toBeLessThan(3000)
  })

  /**
   * Design F1.4: a 500-line `N km + M m` sheet within one frame budget
   * (50 ms). Measured on a recent laptop with this engine: about 17 ms median, 14 ms
   * fastest, against 8 ms for 500 plain lines (`vite-node` benchmark,
   * 2026-09-30). The full suite runs files in parallel
   * on a shared machine (load average above 100 while this was written), so,
   * like the other limits in this file, the in-suite limit is loose: the
   * fastest of 9 runs under 250 ms. It still catches a pathological regression
   * (a pass that went quadratic), not a few milliseconds.
   */
  it('a 500-line sheet of N km + M m evaluates in under 250 ms, fastest of 9 (design F1.4)', () => {
    const units = Array.from({ length: 500 }, (_, i) => `${i + 1} km + ${i + 1} m`)
    let result = evaluateDocument(units)
    const unitTimes: number[] = []
    for (let run = 0; run < 9; run += 1) {
      const started = performance.now()
      result = evaluateDocument(units)
      unitTimes.push(performance.now() - started)
    }
    expect(result.lines[499].display).toBe('500.5')
    expect(result.lines[499].unit).toBe('km')
    expect(Math.min(...unitTimes)).toBeLessThan(250)
  })

  it('2000 plain lines evaluate in under 3 s', () => {
    const lines = Array.from({ length: 2000 }, (_, i) => `${i + 1} * 3`)
    const started = performance.now()
    const result = evaluateDocument(lines)
    const elapsed = performance.now() - started
    expect(result.lines[1999].value).toBe(6000)
    expect(elapsed).toBeLessThan(3000)
  })
})
