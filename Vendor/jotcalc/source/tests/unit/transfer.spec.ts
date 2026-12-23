import { describe, expect, it } from 'vitest'
import { evaluateDocument } from '../../src/modules/engine/evaluate'

describe('Data Transfer Calculations', () => {
  describe('parseDataTransfer', () => {
    it('parses "500 GB at 100 Mbps"', () => {
      const lines = ['500 GB at 100 Mbps']
      const result = evaluateDocument(lines)

      // 500 GB = 500 * 1e9 bytes = 500,000,000,000 bytes
      // 100 Mbps = 100,000,000 bits per second = 12,500,000 bytes per second
      // Time = (500,000,000,000 bytes * 8 bits/byte) / 100,000,000 bps
      // Time = 4,000,000,000,000 / 100,000,000 = 40,000 seconds
      const expectedSeconds = (500 * 1e9 * 8) / (100 * 1e6)

      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)

      // Should display as duration
      expect(result.lines[0].display).toBeDefined()
      expect(result.lines[0].display).toContain('h') // Should show hours
    })

    it('parses "1 TB at 1 Gbps"', () => {
      const lines = ['1 TB at 1 Gbps']
      const result = evaluateDocument(lines)

      // 1 TB = 1e12 bytes, 1 Gbps = 1e9 bits/second
      // Time = (1e12 * 8) / 1e9 = 8000 seconds
      const expectedSeconds = (1e12 * 8) / 1e9

      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)
    })

    it('parses byte rate (MB/s)', () => {
      const lines = ['100 GB at 10 MBps']
      const result = evaluateDocument(lines)

      // 100 GB = 100e9 bytes, 10 MBps = 10 * 1e6 bytes/s * 8 = 80 Mbps
      // Time = (100e9 * 8) / (10 * 1e6 * 8) = 100e9 / (10 * 1e6) = 10000 seconds
      const expectedSeconds = (100e9) / (10 * 1e6)

      expect(result.lines[0].value).toBeCloseTo(expectedSeconds, -1)
    })

    it('handles comma-separated numbers', () => {
      const lines = ['1,000 GB at 100 Mbps']
      const result = evaluateDocument(lines)

      // 1000 GB at 100 Mbps
      const expectedSeconds = (1000 * 1e9 * 8) / (100 * 1e6)

      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)
    })

    it('handles different storage units', () => {
      const lines = [
        '500 MB at 10 Mbps',
        '5 GB at 50 Mbps',
        '10 TB at 1 Gbps',
      ]
      const result = evaluateDocument(lines)

      const expected1 = (500 * 1e6 * 8) / (10 * 1e6) // 400 seconds
      const expected2 = (5 * 1e9 * 8) / (50 * 1e6) // 800 seconds
      const expected3 = (10 * 1e12 * 8) / (1 * 1e9) // 80000 seconds

      expect(result.lines[0].value).toBeCloseTo(expected1)
      expect(result.lines[1].value).toBeCloseTo(expected2)
      expect(result.lines[2].value).toBeCloseTo(expected3)
    })

    it('handles different speed units', () => {
      const lines = [
        '100 GB at 100 Mbps',
        '100 GB at 1 Gbps',
        '1 GB at 10 Mbps',
      ]
      const result = evaluateDocument(lines)

      const expected1 = (100 * 1e9 * 8) / (100 * 1e6)
      const expected2 = (100 * 1e9 * 8) / (1 * 1e9)
      const expected3 = (1 * 1e9 * 8) / (10 * 1e6)

      expect(result.lines[0].value).toBeCloseTo(expected1)
      expect(result.lines[1].value).toBeCloseTo(expected2)
      expect(result.lines[2].value).toBeCloseTo(expected3)
    })

    it('returns error for invalid expressions', () => {
      const lines = ['invalid transfer expression']
      const result = evaluateDocument(lines)

      // Should not parse as data transfer, will try to evaluate normally and fail
      expect(result.lines[0].error || result.lines[0].value === undefined).toBeTruthy()
    })

    it('handles case variations', () => {
      const lines = [
        '100 GB at 50 Mbps',
        '100 gb at 50 mbps',
      ]
      const result = evaluateDocument(lines)

      const expected = (100 * 1e9 * 8) / (50 * 1e6)

      // Both should parse to same value (case insensitive)
      expect(result.lines[0].value).toBeCloseTo(expected)
      expect(result.lines[1].value).toBeCloseTo(expected)
    })
  })

  describe('duration display', () => {
    it('displays seconds for short durations', () => {
      const lines = ['10 GB at 10 Gbps']
      const result = evaluateDocument(lines)

      // 10 GB at 10 Gbps = (10e9 * 8) / 10e9 = 8 seconds
      expect(result.lines[0].display).toContain('s')
      expect(result.lines[0].display).not.toContain('m') // Should not show minutes
    })

    it('displays minutes and seconds', () => {
      const lines = ['100 GB at 1 Gbps']
      const result = evaluateDocument(lines)

      // 100 GB at 1 Gbps = (100e9 * 8) / 1e9 = 800 seconds = 13m 20s
      expect(result.lines[0].display).toContain('m')
      expect(result.lines[0].display).toContain('s')
    })

    it('displays hours for long durations', () => {
      const lines = ['500 GB at 10 Mbps']
      const result = evaluateDocument(lines)

      // Long duration, should show hours
      expect(result.lines[0].display).toContain('h')
    })

    it('displays days for very long durations', () => {
      const lines = ['10 TB at 10 Mbps']
      const result = evaluateDocument(lines)

      // Very long duration, should show days
      expect(result.lines[0].display).toContain('d')
    })
  })

  describe('practical examples', () => {
    it('calculates download time for movie', () => {
      const lines = [
        '# Movie Download',
        'movie_size = 4.7 GB at 50 Mbps',
      ]
      const result = evaluateDocument(lines)

      // 4.7 GB at 50 Mbps
      const expectedSeconds = (4.7 * 1e9 * 8) / (50 * 1e6)
      const movieLine = result.lines.find(l => l.line === 2)

      expect(movieLine?.value).toBeCloseTo(expectedSeconds)
      expect(movieLine?.display).toBeDefined()
    })

    it('calculates backup time', () => {
      const lines = [
        '# Backup Time Estimate',
        'total_data = 2 TB at 100 MBps',
        'minutes = total_data / 60',
      ]
      const result = evaluateDocument(lines)

      const seconds = (2 * 1e12) / (100 * 1e6)
      const minutes = seconds / 60

      const dataLine = result.lines.find(l => l.line === 2)
      const minutesLine = result.lines.find(l => l.line === 3)

      expect(dataLine?.value).toBeCloseTo(seconds)
      expect(minutesLine?.value).toBeCloseTo(minutes, -1)
    })

    it('compares different connection speeds', () => {
      const lines = [
        '# Download 100 GB file',
        'slow = 100 GB at 10 Mbps',
        'medium = 100 GB at 100 Mbps',
        'fast = 100 GB at 1 Gbps',
        'time_saved = slow - fast',
      ]
      const result = evaluateDocument(lines)

      const slow = (100 * 1e9 * 8) / (10 * 1e6)
      const medium = (100 * 1e9 * 8) / (100 * 1e6)
      const fast = (100 * 1e9 * 8) / (1 * 1e9)

      expect(result.lines.find(l => l.line === 2)?.value).toBeCloseTo(slow)
      expect(result.lines.find(l => l.line === 3)?.value).toBeCloseTo(medium)
      expect(result.lines.find(l => l.line === 4)?.value).toBeCloseTo(fast)
      expect(result.lines.find(l => l.line === 5)?.value).toBeCloseTo(slow - fast)
    })
  })

  describe('edge cases', () => {
    it('handles very small files', () => {
      const lines = ['1 MB at 100 Mbps']
      const result = evaluateDocument(lines)

      const expectedSeconds = (1 * 1e6 * 8) / (100 * 1e6)
      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)
    })

    it('handles very large files', () => {
      const lines = ['100 TB at 10 Gbps']
      const result = evaluateDocument(lines)

      const expectedSeconds = (100 * 1e12 * 8) / (10 * 1e9)
      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)
    })

    it('handles fractional values', () => {
      const lines = ['1.5 GB at 50.5 Mbps']
      const result = evaluateDocument(lines)

      const expectedSeconds = (1.5 * 1e9 * 8) / (50.5 * 1e6)
      expect(result.lines[0].value).toBeCloseTo(expectedSeconds)
    })
  })

  describe('integration with other calculations', () => {
    it('can use transfer time in further calculations', () => {
      const lines = [
        'transfer = 100 GB at 100 Mbps',
        'minutes = transfer / 60',
        'hours = minutes / 60',
      ]
      const result = evaluateDocument(lines)

      const seconds = (100 * 1e9 * 8) / (100 * 1e6)
      const minutes = seconds / 60
      const hours = minutes / 60

      expect(result.lines[0].value).toBeCloseTo(seconds)
      expect(result.lines[1].value).toBeCloseTo(minutes)
      expect(result.lines[2].value).toBeCloseTo(hours, 1)
    })

    it('can compare multiple transfers', () => {
      const lines = [
        'file1 = 50 GB at 100 Mbps',
        'file2 = 100 GB at 200 Mbps',
        'total_time = file1 + file2',
      ]
      const result = evaluateDocument(lines)

      const time1 = (50 * 1e9 * 8) / (100 * 1e6)
      const time2 = (100 * 1e9 * 8) / (200 * 1e6)
      const total = time1 + time2

      expect(result.lines[2].value).toBeCloseTo(total)
    })
  })
})
