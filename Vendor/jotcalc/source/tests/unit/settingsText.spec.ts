import { describe, expect, it } from 'vitest'
import {
  folderBackupLines,
  folderBackupNotice,
  formatAgoLong,
  ratesLine,
  sheetCountLabel,
} from '../../src/lib/settingsText'

const NOW = new Date('2026-09-30T12:00:00').getTime()
const MIN = 60_000

describe('sheetCountLabel', () => {
  it('reads "6 sheets saved on this device", singular for one', () => {
    expect(sheetCountLabel(6)).toBe('6 sheets saved on this device')
    expect(sheetCountLabel(1)).toBe('1 sheet saved on this device')
    expect(sheetCountLabel(0)).toBe('No sheets saved on this device yet')
  })
})

describe('formatAgoLong', () => {
  it('spells out minutes, hours and days, singular for one', () => {
    expect(formatAgoLong(NOW - 20_000, NOW)).toBe('just now')
    expect(formatAgoLong(NOW - MIN, NOW)).toBe('1 minute ago')
    expect(formatAgoLong(NOW - 14 * MIN, NOW)).toBe('14 minutes ago')
    expect(formatAgoLong(NOW - 60 * MIN, NOW)).toBe('1 hour ago')
    expect(formatAgoLong(NOW - 3 * 60 * MIN, NOW)).toBe('3 hours ago')
    expect(formatAgoLong(NOW - 2 * 24 * 60 * MIN, NOW)).toBe('2 days ago')
    // A clock that moved backwards is not "-3 minutes ago".
    expect(formatAgoLong(NOW + 3 * MIN, NOW)).toBe('just now')
  })
})

describe('ratesLine', () => {
  const base = { updatedAt: NOW - 14 * MIN, stale: false, refreshing: false, failed: false }

  it('fresh rates read "Updated 14 minutes ago." as on the Settings artboard', () => {
    expect(ratesLine(base, NOW)).toBe('Updated 14 minutes ago. Refreshes hourly while you are online.')
  })

  it('rates from the offline snapshot say they are a saved copy', () => {
    expect(ratesLine({ ...base, stale: true }, NOW)).toBe(
      'Using rates saved 14 minutes ago. Refreshes hourly while you are online.',
    )
  })

  it('a refresh in flight, a failed refresh and the built-in defaults each say so', () => {
    expect(ratesLine({ ...base, refreshing: true }, NOW)).toBe('Fetching the latest rates…')
    expect(ratesLine({ ...base, failed: true }, NOW)).toBe(
      "Couldn't reach the rates service. Using rates from 14 minutes ago.",
    )
    expect(ratesLine({ ...base, updatedAt: null }, NOW)).toBe('Using built-in rates until the latest can be fetched.')
    expect(ratesLine({ ...base, updatedAt: null, failed: true }, NOW)).toBe(
      "Couldn't reach the rates service. Using built-in rates, which may be out of date.",
    )
  })
})

describe('folderBackupLines', () => {
  const base = {
    folderName: 'JotCalc Backups',
    lastWrittenAt: NOW - 14 * MIN,
    refused: false,
    fileName: 'jotcalc-backup.json',
  }

  it('a browser without the folder picker says so and points at Export all…', () => {
    expect(folderBackupLines({ ...base, status: 'unsupported', folderName: null, lastWrittenAt: null }, NOW)).toEqual({
      title: 'Back up to a folder',
      tag: null,
      note: 'Not available in this browser. Chrome and Edge on a computer can do this; Export all… works everywhere.',
      detail: null,
    })
  })

  it('off: what choosing a folder does', () => {
    expect(folderBackupLines({ ...base, status: 'off', folderName: null, lastWrittenAt: null }, NOW)).toEqual({
      title: 'Back up to a folder',
      tag: null,
      note: 'Pick a folder, such as one MEGA or iCloud Drive syncs, and JotCalc keeps a backup file there as you work.',
      detail: null,
    })
  })

  it('on: the folder in the title, the last backup and the file under it, no tag', () => {
    expect(folderBackupLines({ ...base, status: 'on' }, NOW)).toEqual({
      title: 'Backing up to “JotCalc Backups”',
      tag: null,
      note: 'Last backup 14 minutes ago, in jotcalc-backup.json.',
      detail: null,
    })
    expect(folderBackupLines({ ...base, status: 'on', lastWrittenAt: null }, NOW).note).toBe('Writing the first backup…')
  })

  it('paused: a Paused tag, how to stop the browser asking, and when the last backup was', () => {
    expect(folderBackupLines({ ...base, status: 'paused' }, NOW)).toEqual({
      title: 'Backing up to “JotCalc Backups”',
      tag: 'Paused',
      note: 'Your browser wants your OK again on this visit. Choose “Allow on every visit” and it stops asking.',
      detail: 'Last backup 14 minutes ago.',
    })
    expect(folderBackupLines({ ...base, status: 'paused', refused: true }, NOW).note).toBe(
      "The browser didn't allow it. Choose the folder again to carry on, or turn this off.",
    )
    expect(folderBackupLines({ ...base, status: 'paused', lastWrittenAt: null }, NOW).detail).toBeNull()
  })

  it('failed: a Failed tag and what probably happened to the folder', () => {
    expect(folderBackupLines({ ...base, status: 'failed', lastWrittenAt: NOW - 2 * 24 * 60 * MIN }, NOW)).toEqual({
      title: 'Backing up to “JotCalc Backups”',
      tag: 'Failed',
      note: "Couldn't write to this folder. It may have been moved, renamed or deleted; choose it again.",
      detail: 'Last backup 2 days ago.',
    })
  })
})

describe('folderBackupNotice', () => {
  it('names the folder, paused or failed', () => {
    expect(folderBackupNotice('paused', 'JotCalc Backups')).toBe('Backup to “JotCalc Backups” is paused.')
    expect(folderBackupNotice('failed', 'JotCalc Backups')).toBe('Couldn\'t back up to “JotCalc Backups”.')
  })
})
