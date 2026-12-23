export type LineType = 'heading' | 'comment' | 'label' | 'calc' | 'empty'

/**
 * Value category: dates are epoch millis and are excluded from totals; a
 * percent (`vat = 20%`) keeps its fraction in `value` (0.2), shows as `20 %`
 * and is excluded too
 */
export type LineKind = 'number' | 'date' | 'duration' | 'percent'

export type LineResult = {
  line: number
  raw: string
  type: LineType
  display?: string
  value?: number
  section?: string
  error?: string
  /** Value category driving display format and totals exclusion */
  kind?: LineKind
  /** Muted unit rendered next to `display` (e.g. 'in', 'cm', 'USD', 'days') */
  unit?: string
  /**
   * The unit's identity for totals (ADR-20260930-023): `48 in` and
   * `48 inches` share `in`; every clock time (`90 min`, `1 h 30 min`, a
   * transfer, `days until …`) shares `time`. Set on quantity, currency,
   * rate, transfer and `days` duration lines.
   */
  unitKey?: string
  /**
   * The number `display` renders, expressed in `unit` (`48 in` has magnitude
   * 48). For the key `time` it is seconds, so clock times add up. Unset for
   * dates, percents and money rates, which have no summable number.
   */
  magnitude?: number
  /** Section subtotal attached to heading lines */
  subtotal?: number
  /** Abbreviated error for the value cell; full `error` is the tooltip */
  errorShort?: string
}

export type EngineResponse = {
  lines: LineResult[]
  runningTotal: number
  sections: Record<string, number>
  timestamp: number
  lastLineVariable?: string
  logs?: string[]
}
