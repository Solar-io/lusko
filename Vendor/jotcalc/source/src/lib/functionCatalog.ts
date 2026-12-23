/**
 * Functions the engine really evaluates, for the palette's Insert group (P4)
 * and the autocomplete popup (A1). Order is the order they are offered in.
 *
 * tests/unit/functionCatalog.spec.ts runs every `example` through
 * `evaluateDocument`, so an entry the engine does not support fails the suite.
 */

export type FunctionEntry = {
  name: string
  /** Shown in lists, e.g. `sqrt(x)` */
  signature: string
  description: string
  /** A complete line that evaluates */
  example: string
}

export const FUNCTION_CATALOG: readonly FunctionEntry[] = [
  // Arithmetic
  { name: 'sqrt', signature: 'sqrt(x)', description: 'square root', example: 'sqrt(144)' },
  { name: 'cbrt', signature: 'cbrt(x)', description: 'cube root', example: 'cbrt(27)' },
  { name: 'abs', signature: 'abs(x)', description: 'distance from zero', example: 'abs(0 - 12)' },
  { name: 'round', signature: 'round(x)', description: 'nearest whole number', example: 'round(2.6)' },
  { name: 'roundTo', signature: 'roundTo(x, places)', description: 'round to a number of decimal places', example: 'roundTo(3.14159, 2)' },
  { name: 'floor', signature: 'floor(x)', description: 'round down', example: 'floor(2.6)' },
  { name: 'ceil', signature: 'ceil(x)', description: 'round up', example: 'ceil(2.2)' },
  { name: 'trunc', signature: 'trunc(x)', description: 'drop the decimals', example: 'trunc(2.9)' },
  { name: 'min', signature: 'min(a, b, ...)', description: 'smallest of the values', example: 'min(3, 7)' },
  { name: 'max', signature: 'max(a, b, ...)', description: 'largest of the values', example: 'max(3, 7)' },
  { name: 'pow', signature: 'pow(x, y)', description: 'x raised to the power of y', example: 'pow(2, 8)' },
  { name: 'exp', signature: 'exp(x)', description: 'e raised to the power of x', example: 'exp(1)' },
  { name: 'ln', signature: 'ln(x)', description: 'natural logarithm', example: 'ln(10)' },
  { name: 'log', signature: 'log(x)', description: 'base-10 logarithm', example: 'log(100)' },
  { name: 'log10', signature: 'log10(x)', description: 'base-10 logarithm', example: 'log10(1000)' },
  { name: 'log2', signature: 'log2(x)', description: 'base-2 logarithm', example: 'log2(8)' },
  { name: 'hypot', signature: 'hypot(a, b)', description: 'length of the diagonal', example: 'hypot(3, 4)' },
  { name: 'fac', signature: 'fac(n)', description: 'factorial', example: 'fac(5)' },
  // Trigonometry (radians)
  { name: 'sin', signature: 'sin(x)', description: 'sine', example: 'sin(PI / 2)' },
  { name: 'cos', signature: 'cos(x)', description: 'cosine', example: 'cos(0)' },
  { name: 'tan', signature: 'tan(x)', description: 'tangent', example: 'tan(0)' },
  // Dates
  { name: 'today', signature: 'today()', description: "today's date", example: 'today()' },
  { name: 'now', signature: 'now()', description: 'the current date and time', example: 'now()' },
  { name: 'date', signature: 'date("YYYY-MM-DD")', description: 'a calendar date', example: 'date("2026-12-25")' },
  { name: 'addDays', signature: 'addDays(date, days)', description: 'a date some days later', example: 'addDays(today(), 30)' },
  { name: 'addHours', signature: 'addHours(date, hours)', description: 'a time some hours later', example: 'addHours(now(), 6)' },
  { name: 'diffDays', signature: 'diffDays(start, end)', description: 'days between two dates', example: 'diffDays(date("2026-01-01"), date("2026-12-25"))' },
  { name: 'tz', signature: 'tz(date, "Zone/City")', description: 'a time in another time zone', example: 'tz(now(), "Europe/Lisbon")' },
]
