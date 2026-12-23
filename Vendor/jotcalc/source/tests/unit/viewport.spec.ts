import { describe, expect, it } from 'vitest'
import { keyboardAppHeight } from '../../src/lib/viewport'

/**
 * `--app-height` on a phone (build plan 1.6): set from the visual viewport
 * while the system keyboard is up, left unset (so `100dvh` applies) when it is
 * down. Heights are an iPhone 13 (844 tall) with and without its keyboard.
 */
describe('keyboardAppHeight', () => {
  it('is null with the keyboard down: the visual viewport is the whole window', () => {
    expect(keyboardAppHeight(844, 844)).toBeNull()
  })

  it('is the height above the keyboard, in whole pixels, rounded down, while it is up', () => {
    expect(keyboardAppHeight(844, 508)).toBe('508px')
    expect(keyboardAppHeight(844, 507.6)).toBe('507px')
  })

  it('ignores a gap smaller than a keyboard (browser toolbars growing and shrinking)', () => {
    expect(keyboardAppHeight(844, 800)).toBeNull()
    expect(keyboardAppHeight(844, 725)).toBeNull()
    expect(keyboardAppHeight(844, 724)).toBe('724px')
  })

  it('is null for a viewport it cannot read', () => {
    expect(keyboardAppHeight(844, 0)).toBeNull()
    expect(keyboardAppHeight(Number.NaN, 500)).toBeNull()
  })
})
