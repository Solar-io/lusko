import { describe, expect, it } from 'vitest'
import { bodySnippet, buildSheetList, sheetPreview } from '../../src/lib/sheetList'
import { SHEETS } from './fixtures/sheets'

/** Sidebar of the Main artboard: PINNED 2 (Kitchen, Monthly budget), RECENT 4. */

const ids = (rows: Array<{ sheet: { id: string } }>) => rows.map((row) => row.sheet.id)

describe('sheetPreview', () => {
  it('preview is the first non-heading, non-empty line', () => {
    expect(sheetPreview('# Kitchen remodel\n\nstart = Oct 12 2026\n## Materials')).toBe('start = Oct 12 2026')
    expect(sheetPreview('\n  \n## Housing\n  rent = $2,150  ')).toBe('rent = $2,150')
    expect(sheetPreview('# Only a title')).toBe('')
    expect(sheetPreview('')).toBe('')
  })
})

describe('buildSheetList', () => {
  it('pinned and recent are each newest-first and flat is pinned then recent', () => {
    expect(SHEETS).toHaveLength(6)
    const list = buildSheetList(SHEETS, '')

    expect(ids(list.pinned)).toEqual(['kitchen', 'budget'])
    expect(ids(list.recent)).toEqual(['lisbon', 'expense', 'paint', 'mortgage'])
    expect(ids(list.flat)).toEqual(['kitchen', 'budget', 'lisbon', 'expense', 'paint', 'mortgage'])
    expect(list.flat[0]).toEqual({
      sheet: SHEETS[4],
      preview: 'start = 10/12/2026',
      match: null,
      snippet: null,
    })
    expect(list.flat[2].preview).toBe('nights = 6')
  })

  it('filter matches name or body; a body match carries a snippet', () => {
    const list = buildSheetList(SHEETS, '  EXP ')

    expect(ids(list.pinned)).toEqual([])
    expect(ids(list.recent)).toEqual(['lisbon', 'expense'])
    expect(list.flat).toHaveLength(2)

    const [lisbon, expense] = list.flat
    expect(lisbon.match).toBe('body')
    expect(lisbon.snippet).toBe('…// shared expenses, split…')
    expect(expense.match).toBe('name')
    expect(expense.snippet).toBeNull()

    expect(buildSheetList(SHEETS, 'zzz').flat).toEqual([])
  })
})

describe('bodySnippet', () => {
  it('gives twelve characters of context either side, with ellipses where it cut', () => {
    expect(bodySnippet('rent = $2,150', 'rent')).toBe('rent = $2,150')
    expect(bodySnippet('aaaaaaaaaaaaaaaaaaaa needle bbbbbbbbbbbbbbbbbbbb', 'NEEDLE')).toBe(
      '…aaaaaaaaaaa needle bbbbbbbbbbb…',
    )
  })
})
