import { describe, it, expect } from 'vitest'
import { formatAgo, formatRelativeTime } from '../../src/lib/relativeTime'

describe('formatRelativeTime (rail buckets)', () => {
  // Fixed "now": Sep 6 2026, 12:00 local
  const now = new Date(2026, 8, 6, 12, 0, 0).getTime()
  const minute = 60_000
  const hour = 60 * minute
  const day = 24 * hour

  it('renders "Just now" under 60s', () => {
    expect(formatRelativeTime(now - 59_000, now)).toBe('Just now')
    expect(formatRelativeTime(now - 1_000, now)).toBe('Just now')
  })

  it('renders "Today" at 61s when still the same calendar day', () => {
    expect(formatRelativeTime(now - 61_000, now)).toBe('Today')
    expect(formatRelativeTime(new Date(2026, 8, 6, 0, 1).getTime(), now)).toBe('Today')
  })

  it('renders "Yesterday" across midnight even for short absolute ages', () => {
    // 3h ago, but the previous calendar day
    const lateNight = new Date(2026, 8, 6, 0, 30).getTime()
    expect(formatRelativeTime(lateNight - 3 * hour, lateNight)).toBe('Yesterday')
    expect(formatRelativeTime(new Date(2026, 8, 5, 23, 0).getTime(), now)).toBe('Yesterday')
  })

  // Changed for the 2026-09-30 redesign: the "Last week" bucket is gone, the
  // artboards show a short date for anything older than yesterday.
  it('three days ago renders as MMM d', () => {
    expect(formatRelativeTime(now - 3 * day, now)).toBe('Sep 3')
    expect(formatRelativeTime(now - 7 * day, now)).toBe('Aug 30')
    // The first day past "Yesterday".
    expect(formatRelativeTime(new Date(2026, 8, 4, 23, 59).getTime(), now)).toBe('Sep 4')
  })

  // Changed for the same reason: the "Last month" bucket is gone too.
  it('renders "MMM d" for ages past 7 days up to 31 days', () => {
    expect(formatRelativeTime(now - 8 * day, now)).toBe('Aug 29')
    expect(formatRelativeTime(now - 31 * day, now)).toBe('Aug 6')
  })

  it('renders "MMM d" for anything older than a month (decisions Q6)', () => {
    expect(formatRelativeTime(now - 32 * day, now)).toBe('Aug 5')
    expect(formatRelativeTime(now - 60 * day, now)).toBe('Jul 8')
  })

  it('handles the start of a year boundary (older bucket)', () => {
    const janNow = new Date(2027, 0, 15, 9, 0).getTime()
    expect(formatRelativeTime(new Date(2026, 10, 20).getTime(), janNow)).toBe('Nov 20')
  })

  it('treats small clock-skew (future timestamps) as "Just now"', () => {
    expect(formatRelativeTime(now + 30_000, now)).toBe('Just now')
  })
})

describe('formatAgo (running age, e.g. "Rates updated 14 min ago")', () => {
  const now = new Date(2026, 8, 30, 12, 0, 0).getTime()
  const minute = 60_000
  const hour = 60 * minute

  it('formatAgo: 14 min ago / just now / 2 h ago', () => {
    expect(formatAgo(now - 14 * minute, now)).toBe('14 min ago')
    expect(formatAgo(now - 30_000, now)).toBe('just now')
    expect(formatAgo(now - 2 * hour, now)).toBe('2 h ago')
  })

  it('rounds down and switches unit at the hour and the day', () => {
    expect(formatAgo(now - 59 * minute - 59_000, now)).toBe('59 min ago')
    expect(formatAgo(now - 60 * minute, now)).toBe('1 h ago')
    expect(formatAgo(now - 23 * hour, now)).toBe('23 h ago')
    expect(formatAgo(now - 3 * 24 * hour, now)).toBe('3 d ago')
    expect(formatAgo(now + 5_000, now)).toBe('just now')
  })
})
