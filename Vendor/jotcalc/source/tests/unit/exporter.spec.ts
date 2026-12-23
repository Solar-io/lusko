import { describe, expect, it } from 'vitest'
import {
  backupFileName,
  buildBackup,
  parseImportedText,
  sheetToCsv,
  sheetToHtml,
} from '../../src/services/exporter'
import type { SheetRecord } from '../../src/services/db'

const SHEETS: SheetRecord[] = [
  { id: 'a', name: 'Kitchen remodel', content: '# Kitchen remodel\npermit = $340', updatedAt: 1_790_000_000_000, favorite: true },
  { id: 'b', name: 'Untitled', content: '', updatedAt: 1_790_000_100_000 },
]

describe('sheetToHtml', () => {
  it('HTML export escapes < > &', () => {
    const html = sheetToHtml({ name: 'A & B <draft>', content: 'a < b && c > d\n<script>alert(1)</script>' })

    // Deliberate change: every row now ends with a result cell (both lines here are errors).
    expect(html).toContain("<tr><td>1</td><td>a &lt; b &amp;&amp; c &gt; d</td><td>JotCalc can't read this line</td></tr>")
    expect(html).toContain("<tr><td>2</td><td>&lt;script&gt;alert(1)&lt;/script&gt;</td><td>JotCalc can't read this line</td></tr>")
    expect(html).toContain('<title>A &amp; B &lt;draft&gt;</title>')
    expect(html).not.toContain('<script>')
    expect(html).toContain('<meta charset="utf-8">')
  })
})

describe('sheetToCsv', () => {
  it('numbers the lines and doubles quotes', () => {
    // Deliberate change: a result column follows the text.
    expect(sheetToCsv({ content: '// say "hi"\nrent = $2,150' })).toBe(
      'line,text,result\n1,"// say ""hi""",""\n2,"rent = $2,150","2,150.00 USD"',
    )
  })
})

/** One line of each kind the ledger shows a value (or nothing) for. */
const RESULT_SHEET = [
  '# Budget',
  '## Rent',
  'rent = $2,150',
  '// a note',
  '',
  'x = nope × 2',
  'start = Oct 12 2026',
  'board = 48 in',
  'label:',
].join('\n')
const EXPECTED_RESULTS = ['', '', '2,150.00 USD', '', '', 'nope is not defined', 'Oct 12 2026', '48 in', '']

describe('exported results', () => {
  it('CSV has a result column: value and unit as the ledger shows them, errors as their reason', () => {
    const rows = sheetToCsv({ content: RESULT_SHEET }).split('\n')
    expect(rows).toHaveLength(10)
    expect(rows[0]).toBe('line,text,result')
    const results = rows.slice(1).map((row) => row.slice(row.lastIndexOf(',"') + 2, -1))
    expect(results).toEqual(EXPECTED_RESULTS)
  })

  it('HTML has a result cell on every row', () => {
    const html = sheetToHtml({ name: 'Budget', content: RESULT_SHEET })
    const cells = Array.from(html.matchAll(/<tr><td>\d+<\/td><td>[^<]*<\/td><td>([^<]*)<\/td><\/tr>/g), (m) => m[1])
    expect(cells).toHaveLength(9)
    expect(cells).toEqual(EXPECTED_RESULTS)
  })
})

describe('buildBackup', () => {
  it('backup holds every sheet and the format marker', () => {
    const backup = buildBackup(SHEETS, Date.UTC(2026, 8, 30, 12, 0, 0))

    expect(backup).toEqual({
      app: 'jotcalc',
      kind: 'backup',
      version: 1,
      exportedAt: '2026-09-30T12:00:00.000Z',
      sheets: [
        { id: 'a', name: 'Kitchen remodel', content: '# Kitchen remodel\npermit = $340', updatedAt: 1_790_000_000_000, favorite: true },
        { id: 'b', name: 'Untitled', content: '', updatedAt: 1_790_000_100_000 },
      ],
    })
    expect(Object.keys(backup)).toEqual(['app', 'kind', 'version', 'exportedAt', 'sheets'])
    // Survives the JSON round trip the download goes through.
    expect(JSON.parse(JSON.stringify(backup))).toEqual(backup)
  })

  it('names the file by local date', () => {
    expect(backupFileName(new Date(2026, 8, 30, 12, 0, 0).getTime())).toBe('jotcalc-backup-2026-09-30.json')
    expect(backupFileName(new Date(2027, 0, 5, 23, 59, 0).getTime())).toBe('jotcalc-backup-2027-01-05.json')
  })
})

describe('parseImportedText', () => {
  it('imported text loses BOM and CRLF and takes its name from the first # line', () => {
    const parsed = parseImportedText('\uFEFF# Lisbon trip\r\nnights = 6\r\ntotal = nights*138\r\n', 'export (3).txt')

    expect(parsed).toEqual({
      name: 'Lisbon trip',
      content: '# Lisbon trip\nnights = 6\ntotal = nights × 138',
    })
    expect(parsed.content).not.toContain('\r')
    expect(parsed.content.charCodeAt(0)).toBe(35) // '#', not the BOM
  })

  it('falls back to the file name without its extension, then to Untitled', () => {
    expect(parseImportedText('rent = 2150\n', 'Monthly budget.md')).toEqual({
      name: 'Monthly budget',
      content: 'rent = 2,150',
    })
    expect(parseImportedText('5', 'C:\\docs\\notes.v2.txt').name).toBe('notes.v2')
    expect(parseImportedText('5', '').name).toBe('Untitled')
  })

  it('drops exactly one trailing newline', () => {
    expect(parseImportedText('a = 1\n\n', 'x.txt').content).toBe('a = 1\n')
  })
})
