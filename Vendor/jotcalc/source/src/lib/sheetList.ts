import type { SheetRecord } from '../services/db'

/**
 * Sidebar / phone sheet list (D2, D3, M6): preview line, Pinned / Recent
 * split, and the name-or-body filter.
 */

export type SheetListRow = {
  sheet: SheetRecord
  /** First non-heading, non-empty line ('' for a sheet without one) */
  preview: string
  /** How the row matched the filter; null when no filter is active */
  match: 'name' | 'body' | null
  /** Context around a body match; null otherwise */
  snippet: string | null
}

export type SheetList = {
  pinned: SheetListRow[]
  recent: SheetListRow[]
  /** Pinned then recent: the order rows are drawn in, and the order arrow keys walk */
  flat: SheetListRow[]
}

/** The row's one-line preview: the first line that is neither blank nor a `#` heading. */
export function sheetPreview(content: string): string {
  for (const line of content.split('\n')) {
    const trimmed = line.trim()
    if (trimmed === '' || trimmed.startsWith('#')) continue
    return trimmed
  }
  return ''
}

/** Context around the first hit of `query` in a sheet body (moved from SheetRail). */
export function bodySnippet(content: string, query: string): string {
  const needle = query.toLowerCase()
  const idx = content.toLowerCase().indexOf(needle)
  if (idx === -1) return query
  const start = Math.max(0, idx - 12)
  const end = Math.min(content.length, idx + needle.length + 12)
  const text = content.slice(start, end).replace(/\n/g, ' ').trim()
  return `${start > 0 ? '…' : ''}${text}${end < content.length ? '…' : ''}`
}

const newestFirst = (a: SheetListRow, b: SheetListRow) => b.sheet.updatedAt - a.sheet.updatedAt

/**
 * Filter by name or body (case-insensitive substring; a blank query keeps
 * everything), then split into pinned and recent, each newest first.
 */
export function buildSheetList(sheets: readonly SheetRecord[], query: string): SheetList {
  const needle = query.trim().toLowerCase()
  const rows: SheetListRow[] = []
  for (const sheet of sheets) {
    const preview = sheetPreview(sheet.content)
    if (needle === '') {
      rows.push({ sheet, preview, match: null, snippet: null })
    } else if (sheet.name.toLowerCase().includes(needle)) {
      rows.push({ sheet, preview, match: 'name', snippet: null })
    } else if (sheet.content.toLowerCase().includes(needle)) {
      rows.push({ sheet, preview, match: 'body', snippet: bodySnippet(sheet.content, needle) })
    }
  }
  const pinned = rows.filter((row) => row.sheet.favorite === true).sort(newestFirst)
  const recent = rows.filter((row) => row.sheet.favorite !== true).sort(newestFirst)
  return { pinned, recent, flat: [...pinned, ...recent] }
}
