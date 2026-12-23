import { saveAs } from './files'
import type { SheetRecord } from './db'
import { normalizeInput } from '../lib/normalizeInput'
import { deriveSheetTitle } from '../lib/sheetText'
import { copyTextForResult } from '../lib/rowValue'
import { evaluateDocument } from '../modules/engine/evaluate'

/**
 * Import / export (X1, X2, X3). The string and object builders are pure so
 * they can be tested; the `export*` functions at the bottom only wrap them in
 * a Blob and start the download.
 */

const safeName = (name: string) => name.replace(/\s+/g, '_') || 'sheet'

const browserLocale = () => (typeof navigator === 'undefined' ? undefined : navigator.language)

/**
 * What each line's value cell shows, one per line: the value and its unit as
 * the ledger displays them (`2,150.00 USD`, `Oct 12 2026`), an error as its
 * plain reason, and '' for headings, notes, labels and blank lines.
 */
export function lineResults(content: string, locale = 'en-US'): string[] {
  const lines = content.split('\n')
  const results = evaluateDocument(lines, locale).lines
  return lines.map((_, idx) => {
    const result = results[idx]
    return result?.type === 'heading' ? '' : copyTextForResult(result, { locale })
  })
}

const csvField = (text: string) => `"${text.replace(/"/g, '""')}"`

/** `line,text,result` rows; quotes doubled per RFC 4180. */
export function sheetToCsv(sheet: Pick<SheetRecord, 'content'>, locale = 'en-US'): string {
  const results = lineResults(sheet.content, locale)
  const rows = sheet.content
    .split('\n')
    .map((line, idx) => `${idx + 1},${csvField(line)},${csvField(results[idx] ?? '')}`)
  return `line,text,result\n${rows.join('\n')}`
}

function escapeHtml(text: string): string {
  return text
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
}

/** Line number, text and result; all text is escaped, so `<`, `>` and `&` survive as text. */
export function sheetToHtml(sheet: Pick<SheetRecord, 'name' | 'content'>, locale = 'en-US'): string {
  const results = lineResults(sheet.content, locale)
  const rows = sheet.content
    .split('\n')
    .map(
      (line, idx) =>
        `<tr><td>${idx + 1}</td><td>${escapeHtml(line)}</td><td>${escapeHtml(results[idx] ?? '')}</td></tr>`,
    )
    .join('')
  return `<!doctype html><html><head><meta charset="utf-8"><title>${escapeHtml(sheet.name)}</title></head><body><table>${rows}</table></body></html>`
}

export type JotCalcBackup = {
  app: 'jotcalc'
  kind: 'backup'
  version: 1
  /** ISO 8601 */
  exportedAt: string
  sheets: SheetRecord[]
}

export function buildBackup(sheets: readonly SheetRecord[], now: number): JotCalcBackup {
  return {
    app: 'jotcalc',
    kind: 'backup',
    version: 1,
    exportedAt: new Date(now).toISOString(),
    sheets: [...sheets],
  }
}

/** `jotcalc-backup-YYYY-MM-DD.json`, dated in the user's own time zone. */
export function backupFileName(now: number): string {
  const d = new Date(now)
  const pad = (n: number) => String(n).padStart(2, '0')
  return `jotcalc-backup-${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}.json`
}

/**
 * Turn the text of an imported file into sheet content: strip the byte-order
 * mark, normalise line endings, drop one trailing newline (files end with
 * one; sheets do not), and run the same auto-expand typing does. The name is
 * the first `# ` title, else the file name without its extension.
 */
export function parseImportedText(text: string, fileName: string): { name: string; content: string } {
  let body = (text.charCodeAt(0) === 0xfeff ? text.slice(1) : text).replace(/\r\n?/g, '\n')
  if (body.endsWith('\n')) body = body.slice(0, -1)
  const content = normalizeInput(body)
  const fromFile = fileName.replace(/^.*[\\/]/, '').replace(/\.[^.]+$/, '').trim()
  return { name: deriveSheetTitle(content) ?? (fromFile || 'Untitled'), content }
}

export function exportSheetToJson(sheet: SheetRecord) {
  const blob = new Blob([JSON.stringify(sheet, null, 2)], { type: 'application/json' })
  saveAs(blob, `${safeName(sheet.name)}.json`)
}

export function exportSheetToCsv(sheet: SheetRecord) {
  saveAs(new Blob([sheetToCsv(sheet, browserLocale())], { type: 'text/csv' }), `${safeName(sheet.name)}.csv`)
}

export function exportSheetToHtml(sheet: SheetRecord) {
  saveAs(new Blob([sheetToHtml(sheet, browserLocale())], { type: 'text/html' }), `${safeName(sheet.name)}.html`)
}

export function exportAllSheets(sheets: readonly SheetRecord[], now: number = Date.now()) {
  const blob = new Blob([JSON.stringify(buildBackup(sheets, now), null, 2)], { type: 'application/json' })
  saveAs(blob, backupFileName(now))
}
