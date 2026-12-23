import Decimal from 'decimal.js'
import { CURRENCY_SYMBOLS } from './currencyRates'
import { formatApproximate, formatNumber, roundMeasurement } from './format'

/**
 * The unit table (ADR-20260930-019): one source for the engine, the editor's
 * ink and the summary. Symbols match case-sensitively, names do not, and a
 * few spellings with no convention are refused with both readings.
 *
 * Exchange rates are not read here: a currency is a unit whose factor the
 * engine resolves at operation time (quantity.ts).
 */

export type BaseDim = 'L' | 'M' | 'T' | 'Θ' | 'D' | 'A' | 'px' | '$'
export type Dim = Partial<Record<BaseDim, number>>
export type Kind =
  | 'length'
  | 'area'
  | 'volume'
  | 'mass'
  | 'time'
  | 'speed'
  | 'temperature'
  | 'data'
  | 'dataRate'
  | 'energy'
  | 'power'
  | 'pressure'
  | 'frequency'
  | 'angle'
  | 'css'
  | 'fuelEconomy'
  | 'fuelConsumption'
  | 'money'
  | 'moneyRate'
  | 'price'

export type Unit = {
  /** Stable grouping key: 'km', 'MB', 'Mb', 'degF', 'day', 'EUR', 'USD/h', 'km/min' */
  key: string
  /** What a row shows: 'km', '°F', 'day', 'EUR', 'USD/h' */
  symbol: string
  /** Shown when the amount is not 1 (word units only): 'days' */
  plural?: string
  kind: Kind
  dim: Dim
  /** Base units per 1 unit, exact. Money resolves its factor from the rates instead. */
  factor: Decimal
  /** Temperature only: base K = (amount + offset) × factor */
  offset?: Decimal
  /** month, year, decade, century: never converted to or combined with clock time */
  calendar?: true
  /** A compound: { km: 1, h: -1 }. Atoms (km, h, USD) have none. */
  parts?: Readonly<Record<string, number>>
  /** Money: the ISO code */
  currency?: string
  /** Money rate or price: money in `currency` per one `denom` */
  per?: { currency: string; denom: Unit }
}

const KIND_DIM: Record<Exclude<Kind, 'price'>, Dim> = {
  length: { L: 1 },
  area: { L: 2 },
  volume: { L: 3 },
  mass: { M: 1 },
  time: { T: 1 },
  speed: { L: 1, T: -1 },
  temperature: { Θ: 1 },
  data: { D: 1 },
  dataRate: { D: 1, T: -1 },
  energy: { M: 1, L: 2, T: -2 },
  power: { M: 1, L: 2, T: -3 },
  pressure: { M: 1, L: -1, T: -2 },
  frequency: { T: -1 },
  angle: { A: 1 },
  css: { px: 1 },
  fuelEconomy: { L: -2 },
  fuelConsumption: { L: 2 },
  money: { $: 1 },
  moneyRate: { $: 1, T: -1 },
}

/** Kinds a product or quotient of measurements may have (§5.4.4); anything else is refused */
export const COMPOSABLE_KINDS: ReadonlySet<Kind> = new Set<Kind>([
  'length', 'area', 'volume', 'mass', 'time', 'speed', 'data', 'dataRate', 'energy', 'power',
  'pressure', 'frequency', 'fuelEconomy', 'money', 'moneyRate', 'price',
])

/** The kind `dim` measures; area, never fuel consumption, for L² */
export function kindOf(dim: Dim): Kind | null {
  for (const [kind, kindDim] of Object.entries(KIND_DIM) as Array<[Kind, Dim]>) {
    if (kind === 'fuelConsumption') continue
    if (dimEquals(dim, kindDim)) return kind
  }
  // A price: money per one of a measured kind (`USD/kg`)
  if (dim.$ === 1) {
    const per: Dim = {}
    for (const [base, exp] of Object.entries(dim) as Array<[BaseDim, number]>) if (base !== '$') per[base] = -exp
    const perKind = kindOf(per)
    if (perKind !== null && !['time', 'money', 'moneyRate', 'price', 'temperature'].includes(perKind)) return 'price'
  }
  return null
}

export function dimEquals(a: Dim, b: Dim): boolean {
  const keys = new Set([...Object.keys(a), ...Object.keys(b)]) as Set<BaseDim>
  for (const key of keys) if ((a[key] ?? 0) !== (b[key] ?? 0)) return false
  return true
}

export function dimTimes(a: Dim, b: Dim, sign = 1): Dim {
  const out: Dim = { ...a }
  for (const [base, exp] of Object.entries(b) as Array<[BaseDim, number]>) {
    const next = (out[base] ?? 0) + sign * exp
    if (next === 0) delete out[base]
    else out[base] = next
  }
  return out
}

export function isEmptyDim(dim: Dim): boolean {
  return Object.values(dim).every((exp) => exp === 0)
}

// ---------------------------------------------------------------------------
// The table (§7.4)

type Row = {
  key: string
  symbol?: string
  plural?: string
  factor: Decimal.Value
  /** Case-sensitive spellings (the key and the symbol are added) */
  symbols?: string[]
  /** Case-insensitive spellings, plurals included */
  names?: string[]
  offset?: Decimal.Value
  calendar?: true
  parts?: Record<string, number>
  /** For fuel consumption, the one kind not found from its dimension */
  kind?: Kind
}

const PI = Decimal.acos(-1)

const TABLE: Array<[Exclude<Kind, 'money' | 'moneyRate' | 'price'>, Row[]]> = [
  ['length', [
    { key: 'mm', factor: '0.001', names: ['millimeter', 'millimeters', 'millimetre', 'millimetres'] },
    { key: 'cm', factor: '0.01', names: ['centimeter', 'centimeters', 'centimetre', 'centimetres'] },
    { key: 'm', factor: '1', names: ['meter', 'meters', 'metre', 'metres'] },
    { key: 'km', factor: '1000', names: ['kilometer', 'kilometers', 'kilometre', 'kilometres'] },
    { key: 'µm', factor: '1e-6', symbols: ['um'], names: ['micrometer', 'micrometers', 'micrometre', 'micrometres', 'micron', 'microns'] },
    { key: 'in', factor: '0.0254', names: ['inch', 'inches'] },
    { key: 'ft', factor: '0.3048', names: ['foot', 'feet'] },
    { key: 'yd', factor: '0.9144', names: ['yard', 'yards'] },
    { key: 'mi', factor: '1609.344', names: ['mile', 'miles'] },
    { key: 'nmi', factor: '1852', names: ['nauticalmile', 'nauticalmiles', 'nautical mile', 'nautical miles'] },
    { key: 'ly', factor: '9460730472580800', names: ['lightyear', 'lightyears', 'light year', 'light years'] },
  ]],
  ['area', [
    { key: 'mm²', factor: '1e-6', symbols: ['mm2', 'sq mm'], parts: { mm: 2 } },
    { key: 'cm²', factor: '1e-4', symbols: ['cm2', 'sqcm', 'sq cm'], parts: { cm: 2 } },
    { key: 'm²', factor: '1', symbols: ['m2', 'sqm', 'sq m'], names: ['square meter', 'square meters', 'square metre', 'square metres'], parts: { m: 2 } },
    { key: 'km²', factor: '1e6', symbols: ['km2', 'sq km'], parts: { km: 2 } },
    { key: 'in²', factor: '0.00064516', symbols: ['in2', 'sqin', 'sq in'], names: ['square inch', 'square inches'], parts: { in: 2 } },
    { key: 'ft²', factor: '0.09290304', symbols: ['ft2', 'sqft', 'sq ft'], names: ['square foot', 'square feet'], parts: { ft: 2 } },
    { key: 'yd²', factor: '0.83612736', symbols: ['yd2', 'sqyd', 'sq yd'], parts: { yd: 2 } },
    { key: 'mi²', factor: '2589988.110336', symbols: ['mi2', 'sqmi', 'sq mi'], parts: { mi: 2 } },
    { key: 'acre', plural: 'acres', factor: '4046.8564224', symbols: ['ac'], names: ['acres'] },
    { key: 'ha', factor: '10000', names: ['hectare', 'hectares'] },
  ]],
  ['volume', [
    { key: 'mL', factor: '1e-6', symbols: ['ml'], names: ['milliliter', 'milliliters', 'millilitre', 'millilitres'] },
    { key: 'L', factor: '0.001', symbols: ['l'], names: ['liter', 'liters', 'litre', 'litres'] },
    { key: 'm³', factor: '1', symbols: ['m3'], names: ['cubic meter', 'cubic meters', 'cubic metre', 'cubic metres'], parts: { m: 3 } },
    { key: 'cm³', factor: '1e-6', symbols: ['cm3', 'cc'], parts: { cm: 3 } },
    { key: 'in³', factor: '1.6387064e-5', symbols: ['in3'], parts: { in: 3 } },
    { key: 'ft³', factor: '0.028316846592', symbols: ['ft3'], names: ['cubic foot', 'cubic feet'], parts: { ft: 3 } },
    { key: 'gal', factor: '0.003785411784', names: ['gallon', 'gallons'] },
    { key: 'qt', factor: '0.000946352946', names: ['quart', 'quarts'] },
    { key: 'pt', factor: '0.000473176473', names: ['pint', 'pints'] },
    { key: 'cup', plural: 'cups', factor: '0.0002365882365', names: ['cups'] },
    { key: 'fl oz', factor: '2.95735295625e-5', symbols: ['floz', 'fl.oz'], names: ['fluid ounce', 'fluid ounces'] },
    { key: 'tbsp', factor: '1.478676478125e-5', names: ['tablespoon', 'tablespoons'] },
    { key: 'tsp', factor: '4.92892159375e-6', names: ['teaspoon', 'teaspoons'] },
  ]],
  ['mass', [
    { key: 'mg', factor: '1e-6', names: ['milligram', 'milligrams'] },
    { key: 'g', factor: '0.001', names: ['gram', 'grams', 'gramme', 'grammes'] },
    { key: 'kg', factor: '1', names: ['kilogram', 'kilograms', 'kilo', 'kilos'] },
    { key: 't', factor: '1000', names: ['tonne', 'tonnes', 'metric ton', 'metric tons'] },
    { key: 'lb', factor: '0.45359237', symbols: ['lbs'], names: ['pound', 'pounds'] },
    { key: 'oz', factor: '0.028349523125', names: ['ounce', 'ounces'] },
    { key: 'st', factor: '6.35029318', names: ['stone', 'stones'] },
    { key: 'ton', plural: 'tons', factor: '907.18474', names: ['tons', 'short ton', 'short tons'] },
  ]],
  ['time', [
    { key: 'ms', factor: '0.001', names: ['millisecond', 'milliseconds'] },
    { key: 's', factor: '1', symbols: ['sec', 'secs'], names: ['second', 'seconds'] },
    { key: 'min', factor: '60', symbols: ['mins'], names: ['minute', 'minutes'] },
    { key: 'h', factor: '3600', symbols: ['hr', 'hrs'], names: ['hour', 'hours'] },
    { key: 'day', plural: 'days', factor: '86400', symbols: ['d'], names: ['days'] },
    { key: 'week', plural: 'weeks', factor: '604800', symbols: ['wk', 'wks'], names: ['weeks'] },
    // Calendar units (§6.12): exact with each other, never with clock time
    { key: 'month', plural: 'months', factor: '1', symbols: ['mo'], names: ['months'], calendar: true },
    { key: 'year', plural: 'years', factor: '12', symbols: ['yr', 'yrs'], names: ['years'], calendar: true },
    { key: 'decade', plural: 'decades', factor: '120', names: ['decades'], calendar: true },
    { key: 'century', plural: 'centuries', factor: '1200', names: ['centuries'], calendar: true },
  ]],
  ['speed', [
    { key: 'm/s', factor: '1', symbols: ['mps'], parts: { m: 1, s: -1 } },
    { key: 'km/h', factor: new Decimal(1000).div(3600), symbols: ['kph', 'kmh', 'km/hr'], parts: { km: 1, h: -1 } },
    { key: 'mph', factor: '0.44704', symbols: ['mi/h'], parts: { mi: 1, h: -1 } },
    { key: 'ft/s', factor: '0.3048', parts: { ft: 1, s: -1 } },
    { key: 'kn', factor: new Decimal(1852).div(3600), symbols: ['kt'], names: ['knot', 'knots'] },
  ]],
  ['temperature', [
    { key: 'degC', symbol: '°C', factor: '1', offset: '273.15', symbols: ['°C', 'C'], names: ['celsius', 'centigrade'] },
    { key: 'degF', symbol: '°F', factor: new Decimal(5).div(9), offset: '459.67', symbols: ['°F', 'F', 'f'], names: ['fahrenheit'] },
    { key: 'K', factor: '1', offset: '0', names: ['kelvin', 'kelvins'] },
  ]],
  ['data', [
    { key: 'bit', factor: '1', symbols: ['bits'] },
    { key: 'B', factor: '8', names: ['byte', 'bytes'] },
    { key: 'kB', factor: '8e3', symbols: ['KB', 'kb'], names: ['kilobyte', 'kilobytes'] },
    { key: 'MB', factor: '8e6', symbols: ['mb'], names: ['megabyte', 'megabytes'] },
    { key: 'GB', factor: '8e9', symbols: ['gb'], names: ['gigabyte', 'gigabytes'] },
    { key: 'TB', factor: '8e12', symbols: ['tb'], names: ['terabyte', 'terabytes'] },
    { key: 'PB', factor: '8e15', symbols: ['pb'], names: ['petabyte', 'petabytes'] },
    { key: 'KiB', factor: '8192', symbols: ['kib', 'KIB'], names: ['kibibyte', 'kibibytes'] },
    { key: 'MiB', factor: new Decimal(8).mul(new Decimal(1024).pow(2)), symbols: ['mib'], names: ['mebibyte', 'mebibytes'] },
    { key: 'GiB', factor: new Decimal(8).mul(new Decimal(1024).pow(3)), symbols: ['gib'], names: ['gibibyte', 'gibibytes'] },
    { key: 'TiB', factor: new Decimal(8).mul(new Decimal(1024).pow(4)), symbols: ['tib'], names: ['tebibyte', 'tebibytes'] },
    { key: 'PiB', factor: new Decimal(8).mul(new Decimal(1024).pow(5)), symbols: ['pib'], names: ['pebibyte', 'pebibytes'] },
    { key: 'kbit', factor: '1e3', symbols: ['Kb'], names: ['kilobit', 'kilobits'] },
    { key: 'Mb', factor: '1e6', symbols: ['Mbit'], names: ['megabit', 'megabits'] },
    { key: 'Gb', factor: '1e9', symbols: ['Gbit'], names: ['gigabit', 'gigabits'] },
    { key: 'Tb', factor: '1e12', symbols: ['Tbit'], names: ['terabit', 'terabits'] },
    { key: 'Pb', factor: '1e15', symbols: ['Pbit'], names: ['petabit', 'petabits'] },
  ]],
  ['dataRate', [
    { key: 'bps', factor: '1', symbols: ['bit/s'], parts: { bit: 1, s: -1 } },
    { key: 'kbps', factor: '1e3', symbols: ['Kbps', 'Kb/s', 'kbit/s'], parts: { kbit: 1, s: -1 } },
    // Lowercase `mbps` is the network convention, megabits (Solar-io, Q1)
    { key: 'Mbps', factor: '1e6', symbols: ['mbps', 'Mb/s', 'Mbit/s'], parts: { Mb: 1, s: -1 } },
    { key: 'Gbps', factor: '1e9', symbols: ['gbps', 'Gb/s', 'Gbit/s'], parts: { Gb: 1, s: -1 } },
    { key: 'Tbps', factor: '1e12', symbols: ['tbps', 'Tb/s', 'Tbit/s'], parts: { Tb: 1, s: -1 } },
    { key: 'Pbps', factor: '1e15', symbols: ['pbps', 'Pb/s', 'Pbit/s'], parts: { Pb: 1, s: -1 } },
    { key: 'B/s', factor: '8', symbols: ['Bps'], parts: { B: 1, s: -1 } },
    { key: 'kB/s', factor: '8e3', symbols: ['KB/s', 'kBps', 'KBps'], parts: { kB: 1, s: -1 } },
    { key: 'MB/s', factor: '8e6', symbols: ['MBps'], parts: { MB: 1, s: -1 } },
    { key: 'GB/s', factor: '8e9', symbols: ['GBps'], parts: { GB: 1, s: -1 } },
    { key: 'TB/s', factor: '8e12', symbols: ['TBps'], parts: { TB: 1, s: -1 } },
    { key: 'PB/s', factor: '8e15', symbols: ['PBps'], parts: { PB: 1, s: -1 } },
  ]],
  ['energy', [
    { key: 'J', factor: '1', symbols: ['j'], names: ['joule', 'joules'] },
    { key: 'kJ', factor: '1e3', symbols: ['kj'], names: ['kilojoule', 'kilojoules'] },
    { key: 'MJ', factor: '1e6', names: ['megajoule', 'megajoules'] },
    // `cal` is the food calorie (Solar-io, Q8); there is no small calorie
    { key: 'kcal', factor: '4184', symbols: ['cal', 'Cal'], names: ['calorie', 'calories', 'kilocalorie', 'kilocalories', 'food calorie', 'food calories'] },
    { key: 'Wh', factor: '3600', symbols: ['wh'], parts: { W: 1, h: 1 } },
    { key: 'kWh', factor: '3.6e6', symbols: ['kwh'], parts: { kW: 1, h: 1 } },
    { key: 'MWh', factor: '3.6e9', parts: { MW: 1, h: 1 } },
    { key: 'BTU', factor: '1055.05585262', symbols: ['btu'] },
  ]],
  ['power', [
    { key: 'mW', factor: '1e-3', names: ['milliwatt', 'milliwatts'] },
    { key: 'W', factor: '1', names: ['watt', 'watts'] },
    { key: 'kW', factor: '1e3', names: ['kilowatt', 'kilowatts'] },
    { key: 'MW', factor: '1e6', names: ['megawatt', 'megawatts'] },
    { key: 'GW', factor: '1e9', names: ['gigawatt', 'gigawatts'] },
    { key: 'hp', factor: '745.69987158227022', names: ['horsepower'] },
  ]],
  ['pressure', [
    { key: 'Pa', factor: '1', symbols: ['pa'], names: ['pascal', 'pascals'] },
    { key: 'hPa', factor: '100' },
    { key: 'kPa', factor: '1e3', symbols: ['kpa'] },
    { key: 'MPa', factor: '1e6' },
    { key: 'bar', factor: '1e5', names: ['bars'] },
    { key: 'mbar', factor: '100', names: ['millibar', 'millibars'] },
    { key: 'atm', factor: '101325' },
    { key: 'psi', factor: '6894.757293168' },
    { key: 'mmHg', factor: '133.322387415', symbols: ['mmhg'] },
    { key: 'inHg', factor: '3386.388640341', symbols: ['inhg'] },
  ]],
  ['frequency', [
    { key: 'Hz', factor: '1', symbols: ['hz'], names: ['hertz'] },
    { key: 'kHz', factor: '1e3', symbols: ['khz'] },
    { key: 'MHz', factor: '1e6', symbols: ['mhz'] },
    { key: 'GHz', factor: '1e9', symbols: ['ghz'] },
  ]],
  ['angle', [
    { key: 'rad', factor: '1', names: ['radian', 'radians'] },
    { key: 'deg', factor: PI.div(180), symbols: ['°'], names: ['degree', 'degrees'] },
    { key: 'grad', factor: PI.div(200), names: ['gradian', 'gradians'] },
    { key: 'turn', factor: PI.mul(2), names: ['turns'] },
  ]],
  ['css', [
    { key: 'px', factor: '1' },
    { key: 'em', factor: '16' },
    { key: 'rem', factor: '16' },
  ]],
  ['fuelEconomy', [
    { key: 'mpg', factor: new Decimal('1609.344').div('0.003785411784'), parts: { mi: 1, gal: -1 } },
    { key: 'km/L', factor: '1e6', symbols: ['kmpl'], parts: { km: 1, L: -1 } },
  ]],
  ['fuelConsumption', [
    { key: 'L/100km', factor: '1e-8', symbols: ['l100km', 'l/100km'] },
  ]],
]

/**
 * Spellings refused with both readings (§7.3): no convention decides them.
 * The value lists the candidates as the error names them.
 */
export const AMBIGUOUS: Readonly<Record<string, string>> = {
  // Lowercase `c` could be a cup as much as Celsius (QA 2026-10-01); `C` and
  // `°C` stay Celsius
  c: '°C Celsius, cup cups',
  mw: 'mW milliwatts, MW megawatts',
  Mw: 'mW milliwatts, MW megawatts',
  KBPS: 'kbps kilobits/s, kB/s kilobytes/s',
  MBPS: 'Mbps megabits/s, MB/s megabytes/s',
  GBPS: 'Gbps gigabits/s, GB/s gigabytes/s',
  TBPS: 'Tbps terabits/s, TB/s terabytes/s',
  PBPS: 'Pbps petabits/s, PB/s petabytes/s',
  'kb/s': 'kB/s kilobytes/s, kbps kilobits/s',
  'mb/s': 'MB/s megabytes/s, Mbps megabits/s',
  'gb/s': 'GB/s gigabytes/s, Gbps gigabits/s',
  'tb/s': 'TB/s terabytes/s, Tbps terabits/s',
}

export const AMBIGUOUS_UNIT_ERROR = 'Ambiguous unit'

/** A lowercase size (`kb`, `mb`, `gb`, `tb`, `pb`): bytes alone, no convention in a rate */
const LOWERCASE_SIZE_RE = /^([kmgtp])b$/
/** The byte and bit symbols of each lowercase size prefix, and its name */
const SIZE_PREFIX: Record<string, { bytes: string; bits: string; name: string }> = {
  k: { bytes: 'kB', bits: 'kbit', name: 'kilo' },
  m: { bytes: 'MB', bits: 'Mb', name: 'mega' },
  g: { bytes: 'GB', bits: 'Gb', name: 'giga' },
  t: { bytes: 'TB', bits: 'Tb', name: 'tera' },
  p: { bytes: 'PB', bits: 'Pb', name: 'peta' },
}

/**
 * Refuse a lowercase size over a time, however it is written: `mb/s`,
 * `pb/s`, `mb per s`, `gb per second`, `kb/min` (ADR-20260930-019 addendum,
 * QA round 2). The size convention reads `mb` as megabytes and the network
 * convention reads `mbps` as megabits, and neither decides the rate. `pb/s`
 * and every `per` form were read as bytes, while `mb/s` was refused.
 *
 * @param size     the size as typed (`pb`)
 * @param denom    the unit it is per
 * @param spelling the whole rate as the error names it (`pb/s`, `mb per s`)
 */
export function refuseLowercaseRate(size: string, denom: Unit, spelling: string): void {
  const prefix = size.match(LOWERCASE_SIZE_RE)?.[1]
  if (prefix === undefined || denom.kind !== 'time') return
  const listed = AMBIGUOUS[`${prefix}b/${denom.key}`]
  const { bytes, bits, name } = SIZE_PREFIX[prefix]
  const per = denom.symbol
  const readings = listed ?? `${bytes}/${per} ${name}bytes/${per}, ${bits}/${per} ${name}bits/${per}`
  throw new Error(`${AMBIGUOUS_UNIT_ERROR}: ${spelling} (${readings})`)
}

/** `pb/s`, `mb/min`: a lowercase size and a time as one spelling (see `refuseLowercaseRate`) */
function refuseLowercaseRateSpelling(text: string): void {
  const slash = text.match(/^([a-z]+)\/(.+)$/)
  if (!slash || !LOWERCASE_SIZE_RE.test(slash[1])) return
  const denom = SYMBOLS.get(slash[2]) ?? NAMES.get(slash[2].toLowerCase()) ?? foldLookup(slash[2])
  if (denom) refuseLowercaseRate(slash[1], denom, text)
}

const BY_KEY = new Map<string, Unit>()
const SYMBOLS = new Map<string, Unit>()
const NAMES = new Map<string, Unit>()
/** Lower-cased symbol → the units that have it (for fold acceptance) */
const FOLD = new Map<string, Array<{ symbol: string; unit: Unit }>>()
/** Canonical parts key → table unit (`{km:1,h:-1}` → km/h) */
const PARTS_INDEX = new Map<string, Unit>()
const DECLARED: Array<{ spelling: string; key: string; as: 'symbol' | 'name' }> = []

export function partsKey(parts: Readonly<Record<string, number>>): string {
  return Object.entries(parts)
    .filter(([, exp]) => exp !== 0)
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([key, exp]) => `${key}^${exp}`)
    .join(' ')
}

for (const [kind, rows] of TABLE) {
  for (const row of rows) {
    const unit: Unit = {
      key: row.key,
      symbol: row.symbol ?? row.key,
      ...(row.plural ? { plural: row.plural } : {}),
      kind: row.kind ?? kind,
      dim: KIND_DIM[kind],
      factor: new Decimal(row.factor),
      ...(row.offset !== undefined ? { offset: new Decimal(row.offset) } : {}),
      ...(row.calendar ? { calendar: true as const } : {}),
      ...(row.parts ? { parts: row.parts } : {}),
    }
    BY_KEY.set(unit.key, unit)
    for (const symbol of new Set([unit.key, unit.symbol, ...(row.symbols ?? [])])) {
      SYMBOLS.set(symbol, unit)
      DECLARED.push({ spelling: symbol, key: unit.key, as: 'symbol' })
      const folded = FOLD.get(symbol.toLowerCase()) ?? []
      folded.push({ symbol, unit })
      FOLD.set(symbol.toLowerCase(), folded)
    }
    for (const name of row.names ?? []) {
      NAMES.set(name.toLowerCase(), unit)
      DECLARED.push({ spelling: name.toLowerCase(), key: unit.key, as: 'name' })
    }
    if (unit.parts) PARTS_INDEX.set(partsKey(unit.parts), unit)
  }
}

/** Every table unit, for invariant tests */
export function allUnits(): Unit[] {
  return [...BY_KEY.values()]
}

/** Every spelling the table accepts directly: symbols (case as written) and names */
export function lexicon(): { symbols: string[]; names: string[] } {
  return { symbols: [...SYMBOLS.keys()], names: [...NAMES.keys()] }
}

/** Every spelling as the table declares it, duplicates included, for the invariant tests */
export function declarations(): ReadonlyArray<{ spelling: string; key: string; as: 'symbol' | 'name' }> {
  return DECLARED
}

export function unitByKey(key: string): Unit | undefined {
  return BY_KEY.get(key) ?? moneyUnit(key)
}

export function unitByParts(parts: Readonly<Record<string, number>>): Unit | undefined {
  return PARTS_INDEX.get(partsKey(parts))
}

// ---------------------------------------------------------------------------
// Money

export const SIGN_CODE: Readonly<Record<string, string>> = { $: 'USD', '€': 'EUR', '£': 'GBP', '¥': 'JPY' }
const CURRENCY_CODES: ReadonlySet<string> = new Set(CURRENCY_SYMBOLS)

/**
 * Spelled-out names of the supported currencies and coins (lowercase), read
 * like the ISO code. `pound` is not here: it is the unit of mass.
 */
export const CURRENCY_NAMES: Readonly<Record<string, string>> = {
  bitcoin: 'BTC',
  bitcoins: 'BTC',
  ether: 'ETH',
  ethereum: 'ETH',
  solana: 'SOL',
  ripple: 'XRP',
  dogecoin: 'DOGE',
  dollar: 'USD',
  dollars: 'USD',
  euro: 'EUR',
  euros: 'EUR',
  sterling: 'GBP',
  yen: 'JPY',
}
const MONEY = new Map<string, Unit>()

/** A currency word or sign as its ISO code (`eur`, `€` → EUR), or null */
export function currencyCode(word: string): string | null {
  if (SIGN_CODE[word]) return SIGN_CODE[word]
  const upper = word.toUpperCase()
  if (CURRENCY_CODES.has(upper)) return upper
  return CURRENCY_NAMES[word.toLowerCase()] ?? null
}

/** The money unit for an ISO code; its factor comes from the rates (quantity.ts) */
export function moneyUnit(code: string): Unit | undefined {
  if (!CURRENCY_CODES.has(code)) return undefined
  let unit = MONEY.get(code)
  if (!unit) {
    unit = { key: code, symbol: code, kind: 'money', dim: KIND_DIM.money, factor: new Decimal(1), currency: code }
    MONEY.set(code, unit)
  }
  return unit
}

/**
 * Money per one `denom`: a rate when `denom` is a time (`USD/h`), a price
 * otherwise (`USD/kg`). Always composed, never tabled.
 */
export function perUnit(currency: string, denom: Unit): Unit {
  const symbol = `${currency}/${denom.symbol}`
  return {
    key: symbol,
    symbol,
    kind: denom.kind === 'time' ? 'moneyRate' : 'price',
    dim: dimTimes(KIND_DIM.money, denom.dim, -1),
    factor: new Decimal(1),
    per: { currency, denom },
  }
}

// ---------------------------------------------------------------------------
// Lookup (§7.1)

/** Symbols that read the same in any case: no other unit differs from them only by case */
const CASE_FREE: ReadonlySet<string> = new Set([
  'min', 'mins', 'mo', 'month', 'mph', 'mps', 'mpg', 'mmhg', 'lb', 'lbs', 'tbsp', 'bar', 'bit', 'bits',
])

/** True when the first letters of `a` and `b` say milli against mega, or the last say bit against byte */
function foldClash(typed: string, symbol: string): boolean {
  // Spellings with no milli/mega or bit/byte twin: `MIN`, `MPH`, `LB`, `BAR`
  // read as the unit whatever the case
  if (CASE_FREE.has(symbol.toLowerCase())) return false
  if (/[mM]/.test(typed[0]) && typed[0] !== symbol[0]) return true
  // Bit against byte, wherever the letter sits: `Mb/s` is not `MB/s`, and
  // `kBps` is not `kbps`. The two spellings match ignoring case, so their
  // letters line up.
  for (let i = 0; i < typed.length; i += 1) {
    if (/[bB]/.test(typed[i]) && typed[i] !== symbol[i]) return true
  }
  return false
}

function foldLookup(word: string): Unit | null {
  if (word.length < 2) return null
  const matches = FOLD.get(word.toLowerCase())
  if (!matches) return null
  const units = new Set(matches.map((match) => match.unit))
  if (units.size !== 1) return null
  return matches.some((match) => !foldClash(word, match.symbol)) ? matches[0].unit : null
}

/** `km / h` → `km/h`, runs of spaces → one */
function tidy(word: string): string {
  return word.trim().replace(/\s*\/\s*/g, '/').replace(/\s+/g, ' ')
}

/**
 * The unit a spelling names, or null. Throws `Ambiguous unit: mw (mW
 * milliwatts, MW megawatts)` for a spelling with no convention (§7.3).
 */
export function resolveUnit(word: string): Unit | null {
  const text = tidy(word)
  if (Object.prototype.hasOwnProperty.call(AMBIGUOUS, text)) {
    throw new Error(`${AMBIGUOUS_UNIT_ERROR}: ${text} (${AMBIGUOUS[text]})`)
  }
  refuseLowercaseRateSpelling(text)
  return SYMBOLS.get(text) ?? NAMES.get(text.toLowerCase()) ?? foldLookup(text)
}

/**
 * True when the editor should ink `word` as a unit: anything the table
 * resolves, an ambiguous spelling (its error underline says why), a currency
 * code or sign. Never throws.
 */
export function isUnitWord(word: string): boolean {
  const text = tidy(word)
  if (text === '') return false
  if (Object.prototype.hasOwnProperty.call(AMBIGUOUS, text)) return true
  try {
    refuseLowercaseRateSpelling(text)
  } catch {
    return true
  }
  if (currencyCode(text) !== null) return true
  return (SYMBOLS.get(text) ?? NAMES.get(text.toLowerCase()) ?? foldLookup(text)) != null
}

/** Clock time (ms through week): totalled together under the key `time` */
export function isClockTime(unit: Unit): boolean {
  return unit.kind === 'time' && !unit.calendar
}

export const TIME_KEY = 'time'

// ---------------------------------------------------------------------------
// Conversion targets (§7.6)

export type Target =
  | { type: 'unit'; unit: Unit }
  | { type: 'currency'; code: string }
  /** `$/day` (currency set) or the shorthand `/day` (currency undefined) */
  | { type: 'per'; currency?: string; denom: Unit; text: string }

/** Compose two table units into `a / b` (`ft/min`), or the table unit with those parts */
export function divideUnits(a: Unit, b: Unit): Unit | null {
  const parts: Record<string, number> = {}
  for (const [key, exp] of Object.entries(a.parts ?? { [a.key]: 1 })) parts[key] = (parts[key] ?? 0) + exp
  for (const [key, exp] of Object.entries(b.parts ?? { [b.key]: 1 })) parts[key] = (parts[key] ?? 0) - exp
  return composeUnit(parts)
}

/**
 * A unit for a parts map of table atoms: the table unit with those parts
 * (`{km:1,h:-1}` → km/h), or an ad-hoc unit whose symbol joins the parts
 * (`km/min`, `W·day`). Null when an atom is unknown or the kind is not one a
 * result may have.
 */
export function composeUnit(parts: Readonly<Record<string, number>>): Unit | null {
  const tabled = unitByParts(parts)
  if (tabled) return tabled
  const live = Object.entries(parts).filter(([, exp]) => exp !== 0)
  if (live.length === 1 && live[0][1] === 1) {
    const atom = BY_KEY.get(live[0][0])
    if (atom && !atom.currency) return atom
  }
  let dim: Dim = {}
  let factor = new Decimal(1)
  for (const [key, exp] of Object.entries(parts)) {
    if (exp === 0) continue
    const atom = BY_KEY.get(key)
    if (!atom || atom.kind === 'temperature' || atom.currency) return null
    dim = dimTimes(dim, scaleDim(atom.dim, exp))
    factor = factor.mul(atom.factor.pow(exp))
  }
  const kind = kindOf(dim)
  if (kind === null || !COMPOSABLE_KINDS.has(kind) || kind === 'money' || kind === 'moneyRate' || kind === 'price') {
    return null
  }
  const symbol = partsSymbol(parts)
  const calendar = Object.keys(parts).some((key) => BY_KEY.get(key)?.calendar)
  return { key: symbol, symbol, kind, dim, factor, parts, ...(calendar ? { calendar: true as const } : {}) }
}

export function scaleDim(dim: Dim, by: number): Dim {
  const out: Dim = {}
  for (const [base, exp] of Object.entries(dim) as Array<[BaseDim, number]>) out[base] = exp * by
  return out
}

const SUPERSCRIPT: Record<number, string> = { 1: '', 2: '²', 3: '³' }

function power(symbol: string, exp: number): string {
  return `${symbol}${SUPERSCRIPT[exp] ?? `^${exp}`}`
}

/** `{km:1,min:-1}` → `km/min`, `{W:1,day:1}` → `W·day`, `{h:-1}` → `1/h` */
export function partsSymbol(parts: Readonly<Record<string, number>>): string {
  const symbolOf = (key: string) => BY_KEY.get(key)?.symbol ?? key
  const top = Object.entries(parts).filter(([, exp]) => exp > 0).map(([key, exp]) => power(symbolOf(key), exp))
  const bottom = Object.entries(parts).filter(([, exp]) => exp < 0).map(([key, exp]) => power(symbolOf(key), -exp))
  const numerator = top.length > 0 ? top.join('·') : '1'
  return bottom.length > 0 ? `${numerator}/${bottom.join('·')}` : numerator
}

/**
 * What `to …` / `in …` / `as …` names, or null when the text is not a
 * target (`m / 1000`, `cm + 1`). Throws for an ambiguous spelling.
 */
export function parseTargetUnit(text: string): Target | null {
  const target = tidy(text)
  if (target === '') return null
  const shorthand = target.match(/^\/(.+)$/)
  if (shorthand) {
    const denom = resolveUnit(shorthand[1])
    return denom ? { type: 'per', denom, text: target } : null
  }
  const code = currencyCode(target)
  if (code !== null) return { type: 'currency', code }
  const whole = resolveUnit(target)
  if (whole) return { type: 'unit', unit: whole }
  const ratio = target.match(/^([^/]+)\/([^/]+)$/)
  if (!ratio) return null
  const currency = currencyCode(ratio[1])
  const denom = resolveUnit(ratio[2])
  if (!denom) return null
  if (currency !== null) return { type: 'per', currency, denom, text: target }
  const numerator = resolveUnit(ratio[1])
  if (!numerator || numerator.symbol.length < 2 || denom.symbol.length < 2) return null
  const composed = divideUnits(numerator, denom)
  return composed ? { type: 'unit', unit: composed } : null
}

// ---------------------------------------------------------------------------
// Display

/** The label a row shows for `amount` of the unit `key`: `day` / `days`, `°F`, `km/h` */
export function unitLabel(key: string, amount: number): string {
  const unit = BY_KEY.get(key)
  if (!unit) return key
  return unit.plural && Math.abs(amount) !== 1 ? unit.plural : unit.symbol
}

const TIME_PARTS: Array<{ size: number; one: string; many: string }> = [
  { size: 86_400, one: 'day', many: 'days' },
  { size: 3_600, one: 'h', many: 'h' },
  { size: 60, one: 'min', many: 'min' },
  { size: 1, one: 's', many: 's' },
]

/**
 * The parts of a whole number of seconds, largest first, zeros dropped.
 * In decimal: in floats, `1e17 s` split into 9 h 46 min 56 s where it is
 * 9 h 46 min 40 s, because the parts under a day were float residue (QA
 * round 4).
 */
function splitSeconds(total: Decimal): Array<{ size: number; count: Decimal }> {
  const parts: Array<{ size: number; count: Decimal }> = []
  let rest = total
  for (const { size } of TIME_PARTS) {
    const count = rest.divToInt(size)
    rest = rest.minus(count.mul(size))
    if (count.gt(0)) parts.push({ size, count })
  }
  return parts
}

/** At most this many parts are shown (Solar-io, N4) */
const MAX_TIME_PARTS = 3

/** Every integer below 2^53 is a double; above it a double's digits come from BigInt */
const EXACT_SECONDS_LIMIT = 2 ** 53

/** The seconds a double holds, exactly: `2^60` is 1152921504606846976, not …847000 */
function exactSeconds(t: number): Decimal {
  if (Number.isInteger(t) && t >= EXACT_SECONDS_LIMIT) return new Decimal(BigInt(t).toString())
  return new Decimal(t)
}

/** Significant digits a day count may show before it is approximate (ADR-014) */
const MAX_DAY_DIGITS = 15

/**
 * A clock time as its parts, largest first (§6.9, ADR-20260930-025):
 * `1 h 30 min`, `3 days 4 h`, `-1 h 30 min`. Below a minute, seconds at
 * ADR-009 precision (`33.33 s`); otherwise whole seconds, rounded half-up.
 * At most three parts: the last one shown is rounded half-up and parts that
 * round to zero are dropped (`2 days 3 h 59 min 50 s` shows `2 days 4 h`).
 * Weeks are never a part (`400 days`).
 */
export function formatTime(seconds: number, locale = 'en-US'): string {
  const sign = seconds < 0 ? '-' : ''
  const t = Math.abs(seconds)
  if (t < 60) {
    const shown = roundMeasurement(t)
    if (shown < 60) return `${sign}${formatNumber(shown, locale)} s`
  }
  let total = exactSeconds(t).toDecimalPlaces(0, Decimal.ROUND_HALF_UP)
  // A day count too long to show exactly: days in e-notation, no tail
  // (ADR-014 addendum): its hours would be below the precision of the days
  const days = total.divToInt(86_400)
  if (days.sd() > MAX_DAY_DIGITS) return `${sign}${formatApproximate(exactSeconds(t).div(86_400).toNumber(), locale)} days`
  const parts = splitSeconds(total)
  if (parts.length > MAX_TIME_PARTS) {
    const unit = parts[MAX_TIME_PARTS - 1].size
    total = total.div(unit).toDecimalPlaces(0, Decimal.ROUND_HALF_UP).mul(unit)
  }
  const label = splitSeconds(total)
    .map(({ size, count }) => {
      const part = TIME_PARTS.find((p) => p.size === size)!
      return `${formatNumber(count.toNumber(), locale)} ${count.eq(1) ? part.one : part.many}`
    })
    .join(' ')
  return `${sign}${label}`
}

/**
 * The seconds a composite time stands for (before the three-part cap):
 * ADR-009 precision below a minute, otherwise whole seconds rounded half-up.
 * This is a time row's `magnitude`.
 */
export function timeTotalSeconds(seconds: number): number {
  const t = Math.abs(seconds)
  const sign = seconds < 0 ? -1 : 1
  if (t < 60) {
    const shown = roundMeasurement(t)
    if (shown < 60) return sign * shown
  }
  return sign * new Decimal(t).toDecimalPlaces(0, Decimal.ROUND_HALF_UP).toNumber()
}

/**
 * A summary total for one unit key: a composite for `time`, otherwise the
 * number and the unit's label (`4 months`, `96 in`). Currency totals are
 * formatted by the summary itself (fiat cents, ADR-017).
 */
export function formatUnitTotal(key: string, sum: number, locale = 'en-US'): { number: string; unit: string | null } {
  if (key === TIME_KEY) return { number: formatTime(sum, locale), unit: null }
  return { number: formatNumber(sum, locale), unit: unitLabel(key, sum) }
}
