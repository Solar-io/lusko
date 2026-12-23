/**
 * A percent as the parser sees it (ADR-20260930-008): `20%` evaluates to
 * `Percent(0.2)` and a variable or `lineN` holding a percent is one too. The
 * parser's own precedence decides what a percent applies to, so
 * `1 ? 50 : 100 + 10%` is 50 and `5 > 100 + 10%` compares 5 with 110.
 *
 * - `A + P` is A × (1 + P), and `P + A` is the same: `100 + 20%` is 120
 * - `A − P` is A × (1 − P): `100 − 20%` is 80; `P − A` is refused
 * - percents with percents stay a percent: `20% + 5%` is 25%, `−20%`, `50% × 50%`
 * - any other use is the fraction: `100 × 10%` is 10, `100 / 20%` is 500
 *
 * Lives in its own module so the measurement operators (quantity.ts) can
 * recognise it without an import cycle through evaluate.ts.
 */
export class Percent {
  readonly fraction: number
  constructor(fraction: number) {
    this.fraction = fraction
  }
  valueOf(): number {
    return this.fraction
  }
}

/** The engine's message for `20% - 100`; lib/errorWording.ts words it for people */
export const PERCENT_ARITHMETIC_ERROR = 'Percent arithmetic: take a percent from an amount, as in 100 - 20%'
