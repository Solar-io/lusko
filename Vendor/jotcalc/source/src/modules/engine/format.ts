import Decimal from 'decimal.js'

const formats = new Map<string, Intl.NumberFormat>()

/**
 * One Intl.NumberFormat per locale and options. Building one costs far more
 * than formatting with it, and a sheet formats every line on every edit.
 */
function numberFormat(locale: string, options: Intl.NumberFormatOptions): Intl.NumberFormat {
  const key = `${locale}|${JSON.stringify(options)}`
  let format = formats.get(key)
  if (!format) {
    format = new Intl.NumberFormat(locale, options)
    formats.set(key, format)
  }
  return format
}

/**
 * Number formatting shared by the engine, the unit table and the summary.
 * Moved out of evaluate.ts so units.ts can format composite times without an
 * import cycle; evaluate.ts re-exports every name here.
 */

/**
 * A measurement at the precision it is shown with: two decimals, or three
 * significant digits below 1 so a small result never reads 0 (`5 kg to lb`
 * is 11.02, `1 mm to in` is 0.0394). ADR-20260930-009.
 */
export function roundMeasurement(value: number): number {
  if (!Number.isFinite(value) || value === 0) return value
  const exact = new Decimal(value)
  // ADR-009 addendum: a result that is exact to 4 decimals is shown exactly
  // (`1 km + 4 m` is 1.004 km, not 1 km); anything longer keeps the
  // 2-decimal / 3-significant rule (`5 kg to lb` is 11.02)
  const four = exact.toDecimalPlaces(4)
  if (four.eq(exact.toDecimalPlaces(9)) && !four.isZero()) return four.toNumber()
  return (exact.abs().gte(1) ? exact.toDecimalPlaces(2) : exact.toSignificantDigits(3)).toNumber()
}

/** True when `value` has at most 4 decimals (an ADR-009 exact result) */
function isExactFour(value: number): boolean {
  const exact = new Decimal(value)
  return exact.toDecimalPlaces(4).eq(exact)
}

/** A rounded measurement as text: below 1 it keeps its 3 significant digits (0.0000001) */
export function formatMeasurement(value: number, locale = 'en-US'): string {
  if (!Number.isFinite(value) || value === 0 || Math.abs(value) >= 1 || isExactFour(value)) return formatNumber(value, locale)
  if (isTiny(value)) return formatScientific(value, 3, locale)
  return numberFormat(locale, { maximumSignificantDigits: 3 }).format(value)
}

/** Significant digits a shown number may have: a double holds every 15-digit decimal */
const MAX_SHOWN_DIGITS = 15

/** Every integer below 2^53 is a double; above it a double's integer digits are not all known */
const EXACT_INTEGER_LIMIT = 2 ** 53

/**
 * The value a double holds, as a decimal: its shortest form below 2^53, and
 * above it every digit of the integer it is exactly (`2^60` is
 * 1152921504606846976, while its shortest form reads 1152921504606847000).
 */
function heldValue(value: number): Decimal {
  if (Number.isInteger(value) && Math.abs(value) >= EXACT_INTEGER_LIMIT) return new Decimal(BigInt(value).toString())
  return new Decimal(value)
}

/**
 * True when `value` shown to `decimals` places would need more than 15
 * significant digits (ADR-20260930-014 addendum, QA round 4). Grouped, those
 * digits would look exact and are not: `2^60` showed 1,152,921,504,606,850,000
 * (it is …846,976) and `1e15 + 0.3` …000.25. Trailing zeros of a whole
 * number do not count, so `1e21` is still shown in full.
 */
export function needsScientific(value: number, decimals: number): boolean {
  if (!Number.isFinite(value) || value === 0) return false
  return heldValue(value).toDecimalPlaces(decimals, Decimal.ROUND_HALF_UP).sd() > MAX_SHOWN_DIGITS
}

/**
 * A value too long to show exactly, in the scientific form of the tiny-value
 * rule: always 15 significant digits, so the notation itself says it is
 * rounded (`1.15292150460685e18`, `1.00000000000000e15`).
 */
export function formatApproximate(value: number, locale = 'en-US'): string {
  return numberFormat(locale, {
    notation: 'scientific',
    minimumSignificantDigits: MAX_SHOWN_DIGITS,
    maximumSignificantDigits: MAX_SHOWN_DIGITS,
  })
    .format(value)
    .replace('E', 'e')
}

/**
 * Six decimals, except below 0.001 where six decimals would keep three
 * significant digits or fewer (`1e-7` read 0): there it shows up to six
 * significant digits (`0.0000001`, `0.000001234`). ADR-20260930-014. A value
 * that needs more than 15 significant digits is scientific.
 */
export function formatNumber(value: number, locale = 'en-US'): string {
  if (isTiny(value)) return formatScientific(value, 6, locale)
  if (needsScientific(value, 6)) return formatApproximate(value, locale)
  if (value !== 0 && Number.isFinite(value) && Math.abs(value) < 0.001) {
    return numberFormat(locale, { maximumSignificantDigits: 6 }).format(value)
  }
  return numberFormat(locale, { maximumFractionDigits: 6 }).format(value)
}

/** Below 1e-9 a value is shown in scientific notation, not as a row of zeros */
function isTiny(value: number): boolean {
  return value !== 0 && Number.isFinite(value) && Math.abs(value) < 1e-9
}

/** `1e-300`, `1.234e-10`: the locale's digits with a lower-case `e` */
function formatScientific(value: number, digits: number, locale: string): string {
  return numberFormat(locale, { notation: 'scientific', maximumSignificantDigits: digits })
    .format(value)
    .replace('E', 'e')
}

/** Below one cent a fiat amount shows its significant digits (0.0064), not 0.01 */
function isSubCent(value: number): boolean {
  return value !== 0 && Number.isFinite(value) && Math.abs(value) < 0.01
}

/**
 * A fiat amount at the precision its row shows (ADR-20260930-017): cents, or
 * two significant digits below one cent. This is the one rounding of a fiat
 * amount: the row is formatted from it (`formatCurrency`) and totals add it
 * (`magnitude`), so a row and its TOTAL cannot disagree.
 *
 * It rounds half-up on the number as written, its shortest decimal form
 * (`String(1.005)` is `1.005`, so 1.01), never on the binary double, which
 * for 1.005 is 1.00499999999999989… and `toFixed(2)` gave 1.00 while the row
 * showed 1.01 (ADR-20260930-017 addendum, QA 2026-10-01).
 */
export function roundFiat(amount: number): number {
  if (!Number.isFinite(amount) || amount === 0) return amount
  // decimal.js reads a number through its shortest string (`String(amount)`)
  const written = new Decimal(String(amount))
  return (isSubCent(amount) ? written.toSignificantDigits(2, Decimal.ROUND_HALF_UP) : written.toDecimalPlaces(2, Decimal.ROUND_HALF_UP)).toNumber()
}

/**
 * A fiat amount as its row shows it: `roundFiat` first, then formatted with
 * no rounding left to do, so the text is exactly the number totals add.
 */
export function formatCurrency(value: number, locale = 'en-US'): string {
  const shown = roundFiat(value)
  if (isTiny(shown)) return formatScientific(shown, 2, locale)
  if (needsScientific(shown, 2)) return formatApproximate(shown, locale)
  if (isSubCent(shown)) {
    return numberFormat(locale, { maximumSignificantDigits: 2 }).format(shown)
  }
  return numberFormat(locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(shown)
}
