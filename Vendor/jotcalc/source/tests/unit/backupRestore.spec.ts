import { describe, expect, it } from 'vitest'
import { ImportFileError, parseBackup, planBackupRestore, restoreSummary } from '../../src/services/backupRestore'
import { buildBackup } from '../../src/services/exporter'

const A = { id: 'a', name: 'A', content: '# A\n1', updatedAt: 100 }
const B = { id: 'b', name: 'B', content: '# B\n2', updatedAt: 200, favorite: true, folder: 'Home' }

describe('planBackupRestore', () => {
  it('adds a sheet whose id is not stored, exactly as exported', () => {
    expect(planBackupRestore([], [B])).toEqual({ toWrite: [B], added: 1, updated: 0, skipped: 0 })
  })

  it('replaces a stored sheet only when the backup copy is newer', () => {
    const newer = { ...A, content: '# A\n99', updatedAt: 150 }
    expect(planBackupRestore([A], [newer])).toEqual({ toWrite: [newer], added: 0, updated: 1, skipped: 0 })
  })

  it('keeps a stored sheet that is newer than the backup copy', () => {
    const local = { ...A, content: '# A\nlocal edit', updatedAt: 300 }
    expect(planBackupRestore([local], [A])).toEqual({ toWrite: [], added: 0, updated: 0, skipped: 1 })
  })

  it('keeps the stored sheet when the times are equal, so a second restore adds nothing', () => {
    expect(planBackupRestore([A, B], [A, B])).toEqual({ toWrite: [], added: 0, updated: 0, skipped: 2 })
  })

  it('counts each kind separately in one pass', () => {
    const local = [A, { ...B, updatedAt: 500 }]
    const incoming = [{ ...A, updatedAt: 120 }, B, { id: 'c', name: 'C', content: '# C', updatedAt: 1 }]
    const plan = planBackupRestore(local, incoming)
    expect([plan.added, plan.updated, plan.skipped]).toEqual([1, 1, 1])
    expect(plan.toWrite.map((s) => s.id).sort()).toEqual(['a', 'c'])
  })

  it('uses only the newest copy when the file repeats an id', () => {
    const plan = planBackupRestore([], [A, { ...A, content: '# A\nlater', updatedAt: 400 }])
    expect(plan.toWrite).toEqual([{ ...A, content: '# A\nlater', updatedAt: 400 }])
    expect(plan.added).toBe(1)
  })
})

describe('parseBackup', () => {
  it('reads a backup written by buildBackup, keeping pin and folder', () => {
    expect(parseBackup(JSON.stringify(buildBackup([A, B], 0)))).toEqual([A, B])
  })

  it('treats a saved time in the future as now, so it cannot outrank later edits', () => {
    const future = { id: 'f1', name: 'F', content: '1', updatedAt: 32503680000000 }
    const text = JSON.stringify({ app: 'jotcalc', kind: 'backup', version: 1, exportedAt: 'x', sheets: [future] })
    const before = Date.now()
    const [sheet] = parseBackup(text) ?? []
    expect(sheet.updatedAt).toBeGreaterThanOrEqual(before)
    expect(sheet.updatedAt).toBeLessThanOrEqual(Date.now())
  })

  it('reads a backup written under the earlier app name', () => {
    const text = JSON.stringify({ app: 'solve', kind: 'backup', version: 1, exportedAt: 'x', sheets: [B] })
    expect(parseBackup(text)).toEqual([B])
  })

  it.each([
    ['a text file', '# Budget\n1 + 1'],
    ['JSON that is not a backup', '{"name":"Trip","content":"# Trip"}'],
    ['a JSON list', '[1,2]'],
    ['a different app that is not a backup', '{"app":"other","sheets":[]}'],
  ])('leaves %s to the ordinary import', (_label, text) => {
    expect(parseBackup(text)).toBeNull()
  })

  it.each([
    ['sheets missing', { app: 'jotcalc', kind: 'backup', version: 1 }],
    ['sheets not a list', { app: 'jotcalc', kind: 'backup', version: 1, sheets: {} }],
    ['an unknown version', { app: 'jotcalc', kind: 'backup', version: 2, sheets: [] }],
    ['another app', { app: 'other', kind: 'backup', version: 1, sheets: [] }],
    ['a sheet without an id', { app: 'jotcalc', kind: 'backup', version: 1, sheets: [{ name: 'x', content: '', updatedAt: 1 }] }],
    ['a sheet without a time', { app: 'jotcalc', kind: 'backup', version: 1, sheets: [A, { id: 'q', name: 'x', content: '' }] }],
  ])('rejects a damaged backup (%s) instead of importing part of it', (_label, data) => {
    expect(() => parseBackup(JSON.stringify(data))).toThrow(ImportFileError)
  })
})

describe('restoreSummary', () => {
  it('says what happened in plain words', () => {
    expect(restoreSummary(3, 0, 0)).toBe('Restored 3 sheets.')
    expect(restoreSummary(1, 1, 2)).toBe(
      'Restored 1 sheet. Updated 1 sheet from the backup. Kept 2 sheets as they are: already up to date or edited since.',
    )
    expect(restoreSummary(0, 0, 1)).toBe('Kept 1 sheet as it is: already up to date or edited since.')
    expect(restoreSummary(0, 0, 0)).toBe('The backup had no sheets.')
  })
})
