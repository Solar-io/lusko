import type { SheetRecord } from '../../../src/services/db'

/**
 * Sample sheets copied from the design artboards
 * (docs/design_handoff_2026-09-30/artboards/Main.dc.html, Focus.dc.html,
 * Palette.dc.html), in the form the editor stores them (operators already
 * expanded to their display glyphs).
 *
 * One deliberate difference: the artboard writes the Kitchen remodel dates as
 * `start = Oct 12 2026` and `start + 6 weeks`. The engine does not read either
 * form today, so they are written here as the date syntax it does read. Both
 * are dates, which are neither values nor skipped lines, so every total and
 * count on the artboard is unaffected.
 */
export const KITCHEN_LINES = [
  '# Kitchen remodel', // 1
  'start = 10/12/2026', // 2
  'addDays(start, 42)', // 3
  '', // 4
  '## Materials', // 5
  'cabinets = 14 × $385', // 6   5,390.00
  'countertop = 42 × $68', // 7  2,856.00
  'tile = $1.2k', // 8           1,200.00
  'hardware = 28 × $9.50', // 9    266.00
  '', // 10
  '## Labor', // 11
  'demo = 2 × 8 × $65', // 12    1,040.00
  'install = 5 × 8 × $85', // 13 3,400.00
  'electrician = 6 × $110', // 14  660.00
  '', // 15
  '## Fees', // 16
  'permit = $340', // 17           340.00
  'disposal = dumpster × 2', // 18 error
  '// get two more quotes before booking', // 19
]

export const LISBON_CONTENT = [
  '# Lisbon trip',
  'nights = 6',
  'travelers = 2',
  'rate = 138 EUR',
  'stay = rate × nights',
  'stay in USD',
  'flights = travelers × $412',
  '',
  '// shared expenses, split evenly',
  'shared = $640',
].join('\n')

const DAY = 24 * 60 * 60 * 1000
/** Sep 30 2026, 12:00 UTC: "now" on the artboards */
export const NOW = Date.UTC(2026, 8, 30, 12)

/** The six sheets in the Main artboard's sidebar: two pinned, four recent. */
export const SHEETS: SheetRecord[] = [
  { id: 'paint', name: 'Paint coverage', content: '# Paint coverage\n126 in to cm', updatedAt: NOW - 11 * DAY },
  { id: 'budget', name: 'Monthly budget', content: '# Monthly budget\nrent = $2,150', updatedAt: NOW - 3_600_000, favorite: true },
  { id: 'lisbon', name: 'Lisbon trip', content: LISBON_CONTENT, updatedAt: NOW - DAY },
  { id: 'mortgage', name: 'Mortgage what-if', content: '# Mortgage what-if\nprincipal = $420k', updatedAt: NOW - 18 * DAY, favorite: false },
  { id: 'kitchen', name: 'Kitchen remodel', content: KITCHEN_LINES.join('\n'), updatedAt: NOW - 1_000, favorite: true },
  { id: 'expense', name: 'Expense report Q3', content: '# Expense report Q3\nmileage = 412 × $0.67', updatedAt: NOW - 6 * DAY },
]
