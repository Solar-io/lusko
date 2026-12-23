import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'
import { DateTime } from 'luxon'

describe('Date and Time Functions', () => {
  describe('date()', () => {
    it('parses ISO date strings', () => {
      const lines = ['date("2025-01-01")', 'date("2025-12-31")']
      const result = evaluateDocument(lines)

      const jan1 = DateTime.fromISO('2025-01-01').toMillis()
      const dec31 = DateTime.fromISO('2025-12-31').toMillis()

      expect(result.lines[0].value).toBeCloseTo(jan1, -3) // Within milliseconds
      expect(result.lines[1].value).toBeCloseTo(dec31, -3)
    })

    it('handles timezone parameter', () => {
      const lines = ['date("2025-01-01", "UTC")', 'date("2025-01-01", "America/New_York")']
      const result = evaluateDocument(lines)

      const utc = DateTime.fromISO('2025-01-01', { zone: 'UTC' }).toMillis()
      const ny = DateTime.fromISO('2025-01-01', { zone: 'America/New_York' }).toMillis()

      expect(result.lines[0].value).toBeCloseTo(utc, -3)
      expect(result.lines[1].value).toBeCloseTo(ny, -3)
      // New York time should be different from UTC
      expect(Math.abs((result.lines[0].value ?? 0) - (result.lines[1].value ?? 0))).toBeGreaterThan(0)
    })

    it('handles date with time', () => {
      const lines = ['date("2025-01-01T12:00:00")']
      const result = evaluateDocument(lines)

      const expected = DateTime.fromISO('2025-01-01T12:00:00').toMillis()
      expect(result.lines[0].value).toBeCloseTo(expected, -3)
    })
  })

  describe('today()', () => {
    it('returns today at start of day', () => {
      const lines = ['today()']
      const result = evaluateDocument(lines)

      const expected = DateTime.now().startOf('day').toMillis()
      const value = result.lines[0].value ?? 0

      // Should be within a few milliseconds of expected
      expect(Math.abs(value - expected)).toBeLessThan(1000)
    })

    it('respects timezone parameter', () => {
      const lines = ['today("UTC")', 'today("America/Los_Angeles")']
      const result = evaluateDocument(lines)

      const utcToday = DateTime.now().setZone('UTC').startOf('day').toMillis()
      const laToday = DateTime.now().setZone('America/Los_Angeles').startOf('day').toMillis()

      expect(result.lines[0].value).toBeCloseTo(utcToday, -3)
      expect(result.lines[1].value).toBeCloseTo(laToday, -3)
    })
  })

  describe('now()', () => {
    it('returns current timestamp', () => {
      const before = DateTime.now().toMillis()
      const lines = ['now()']
      const result = evaluateDocument(lines)
      const after = DateTime.now().toMillis()

      const value = result.lines[0].value ?? 0
      expect(value).toBeGreaterThanOrEqual(before)
      expect(value).toBeLessThanOrEqual(after)
    })

    it('respects timezone parameter', () => {
      const lines = ['now("UTC")', 'now("Asia/Tokyo")']
      const result = evaluateDocument(lines)

      // Both should be very close to current time regardless of zone
      const currentTime = DateTime.now().toMillis()
      expect(Math.abs((result.lines[0].value ?? 0) - currentTime)).toBeLessThan(1000)
      expect(Math.abs((result.lines[1].value ?? 0) - currentTime)).toBeLessThan(1000)
    })
  })

  describe('addDays()', () => {
    it('adds days correctly', () => {
      const lines = [
        'start = date("2025-01-01")',
        'addDays(start, 7)',
        'addDays(start, 30)',
        'addDays(start, -1)',
      ]
      const result = evaluateDocument(lines)

      const start = DateTime.fromISO('2025-01-01').toMillis()
      const plus7 = DateTime.fromMillis(start).plus({ days: 7 }).toMillis()
      const plus30 = DateTime.fromMillis(start).plus({ days: 30 }).toMillis()
      const minus1 = DateTime.fromMillis(start).plus({ days: -1 }).toMillis()

      expect(result.lines[1].value).toBeCloseTo(plus7, -3)
      expect(result.lines[2].value).toBeCloseTo(plus30, -3)
      expect(result.lines[3].value).toBeCloseTo(minus1, -3)
    })

    it('handles leap years', () => {
      const lines = [
        'feb28 = date("2024-02-28")', // 2024 is a leap year
        'addDays(feb28, 1)',
        'addDays(feb28, 2)',
      ]
      const result = evaluateDocument(lines)

      const feb28 = DateTime.fromISO('2024-02-28').toMillis()
      const feb29 = DateTime.fromMillis(feb28).plus({ days: 1 }).toMillis()
      const mar1 = DateTime.fromMillis(feb28).plus({ days: 2 }).toMillis()

      expect(result.lines[1].value).toBeCloseTo(feb29, -3)
      expect(result.lines[2].value).toBeCloseTo(mar1, -3)

      // Verify display shows Feb 29
      expect(result.lines[1].display).toContain('Feb 29 2024')
    })
  })

  describe('addHours()', () => {
    it('adds hours correctly', () => {
      const lines = [
        'start = date("2025-01-01T00:00:00")',
        'addHours(start, 12)',
        'addHours(start, 24)',
        'addHours(start, -6)',
      ]
      const result = evaluateDocument(lines)

      const start = DateTime.fromISO('2025-01-01T00:00:00').toMillis()
      const plus12 = DateTime.fromMillis(start).plus({ hours: 12 }).toMillis()
      const plus24 = DateTime.fromMillis(start).plus({ hours: 24 }).toMillis()
      const minus6 = DateTime.fromMillis(start).plus({ hours: -6 }).toMillis()

      expect(result.lines[1].value).toBeCloseTo(plus12, -3)
      expect(result.lines[2].value).toBeCloseTo(plus24, -3)
      expect(result.lines[3].value).toBeCloseTo(minus6, -3)
    })

    it('crosses day boundaries', () => {
      const lines = [
        'midnight = date("2025-01-01T00:00:00")',
        'addHours(midnight, 25)',
      ]
      const result = evaluateDocument(lines)

      const midnight = DateTime.fromISO('2025-01-01T00:00:00').toMillis()
      const nextDay1AM = DateTime.fromMillis(midnight).plus({ hours: 25 }).toMillis()

      expect(result.lines[1].value).toBeCloseTo(nextDay1AM, -3)
      expect(result.lines[1].display).toContain('Jan 2 2025')
    })
  })

  describe('diffDays()', () => {
    it('calculates difference in days', () => {
      const lines = [
        'start = date("2025-01-01")',
        'end = date("2025-01-08")',
        'diffDays(start, end)',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[2].value).toBeCloseTo(7)
    })

    it('handles negative differences', () => {
      const lines = [
        'start = date("2025-01-08")',
        'end = date("2025-01-01")',
        'diffDays(start, end)',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[2].value).toBeCloseTo(-7)
    })

    it('handles same day', () => {
      const lines = [
        'day = date("2025-01-01")',
        'diffDays(day, day)',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[1].value).toBeCloseTo(0)
    })

    it('handles fractional days', () => {
      const lines = [
        'start = date("2025-01-01T00:00:00")',
        'end = date("2025-01-01T12:00:00")',
        'diffDays(start, end)',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[2].value).toBeCloseTo(0.5)
    })
  })

  describe('tz()', () => {
    it('converts timezone and returns timestamp', () => {
      const lines = [
        'utc = date("2025-01-01T12:00:00", "UTC")',
        'tz(utc, "America/New_York")',
      ]
      const result = evaluateDocument(lines)

      const utcTime = DateTime.fromISO('2025-01-01T12:00:00', { zone: 'UTC' }).toMillis()
      const nyTime = DateTime.fromMillis(utcTime).setZone('America/New_York').toMillis()

      // The value should be the same timestamp (millis since epoch doesn't change)
      expect(result.lines[1].value).toBeCloseTo(nyTime, -3)

      // But the display should show the converted timezone
      expect(result.lines[1].display).toBeDefined()
    })

    it('handles multiple timezone conversions', () => {
      const lines = [
        'utc = date("2025-01-01T12:00:00", "UTC")',
        'tokyo = tz(utc, "Asia/Tokyo")',
        'london = tz(utc, "Europe/London")',
      ]
      const result = evaluateDocument(lines)

      const utcTime = DateTime.fromISO('2025-01-01T12:00:00', { zone: 'UTC' }).toMillis()

      // All should have same underlying millisecond value
      expect(result.lines[0].value).toBeCloseTo(utcTime, -3)
      expect(result.lines[1].value).toBeCloseTo(utcTime, -3)
      expect(result.lines[2].value).toBeCloseTo(utcTime, -3)
    })
  })

  describe('complex date operations', () => {
    it('calculates project duration', () => {
      const lines = [
        'start = date("2025-01-01")',
        'end = date("2025-03-31")',
        'duration = diffDays(start, end)',
        // diffDays is a day quantity (QA round 4): weeks come from `to weeks`
        'weeks = duration to weeks',
      ]
      const result = evaluateDocument(lines)

      const days = DateTime.fromISO('2025-03-31').diff(DateTime.fromISO('2025-01-01'), 'days').days
      expect(result.lines[2].value).toBeCloseTo(days)
      expect(result.lines[3].value).toBeCloseTo(days / 7, 1)
    })

    it('calculates deadline from today', () => {
      const lines = [
        'start = today()',
        'deadline = addDays(start, 30)',
        'remaining = diffDays(start, deadline)',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[2].value).toBeCloseTo(30)
    })

    it('handles time arithmetic with mixed operations', () => {
      const lines = [
        'start = date("2025-01-01T09:00:00")',
        'lunch = addHours(start, 3)',
        'end = addHours(lunch, 5)',
        // diffDays is a day quantity (QA round 4): hours come from `to h`
        'total_hours = diffDays(start, end) to h',
      ]
      const result = evaluateDocument(lines)

      expect(result.lines[3].value).toBeCloseTo(8) // 8-hour workday
    })
  })

  describe('edge cases', () => {
    it('handles invalid date strings gracefully', () => {
      const lines = ['date("invalid-date")']
      const result = evaluateDocument(lines)

      // Should either return NaN or error
      const value = result.lines[0].value
      expect(value === undefined || isNaN(value) || result.lines[0].error).toBeTruthy()
    })

    it('handles very large date differences', () => {
      const lines = [
        'past = date("2000-01-01")',
        'future = date("2100-01-01")',
        'diffDays(past, future)',
      ]
      const result = evaluateDocument(lines)

      const days = DateTime.fromISO('2100-01-01').diff(DateTime.fromISO('2000-01-01'), 'days').days
      expect(result.lines[2].value).toBeCloseTo(days, 0)
    })

    it('handles daylight saving time transitions', () => {
      const lines = [
        // March 10, 2024 is when DST starts in US
        'before_dst = date("2024-03-10T01:00:00", "America/New_York")',
        'after_dst = addHours(before_dst, 2)',
      ]
      const result = evaluateDocument(lines)

      const before = DateTime.fromISO('2024-03-10T01:00:00', { zone: 'America/New_York' }).toMillis()
      const after = DateTime.fromMillis(before).plus({ hours: 2 }).toMillis()

      expect(result.lines[0].value).toBeCloseTo(before, -3)
      expect(result.lines[1].value).toBeCloseTo(after, -3)
    })
  })

  describe('display formatting', () => {
    it('displays dates as MMM d yyyy', () => {
      const lines = ['date("2025-06-15T10:30:00")']
      const result = evaluateDocument(lines)

      expect(result.lines[0].display).toBe('Jun 15 2025')
    })

    it('displays timezone-converted dates', () => {
      const lines = [
        'utc = date("2025-01-01T00:00:00", "UTC")',
        'tz(utc, "Asia/Tokyo")',
      ]
      const result = evaluateDocument(lines)

      // Rendered in the local zone; the exact calendar day depends on the
      // runner's zone, so assert the format shape, not the ISO `T` marker.
      expect(result.lines[1].display).toMatch(/^[A-Z][a-z]{2} \d{1,2} \d{4}$/)
    })
  })
})
