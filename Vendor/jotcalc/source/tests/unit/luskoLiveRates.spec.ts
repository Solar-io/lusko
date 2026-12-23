// Added by Lusko on 2026-12-22.
import { afterEach, describe, expect, it } from 'vitest'
import { liveRatesOn } from '../../src/lib/luskoLiveRates'

describe('liveRatesOn', () => {
  afterEach(() => {
    delete window.__luskoLiveRates
  })

  it('is on unless Lusko says off', () => {
    expect(liveRatesOn()).toBe(true)
    window.__luskoLiveRates = false
    expect(liveRatesOn()).toBe(false)
    window.__luskoLiveRates = true
    expect(liveRatesOn()).toBe(true)
  })
})
