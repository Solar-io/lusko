import { readFileSync } from 'node:fs'
import { resolve } from 'node:path'
import { fireEvent, render, renderHook, screen } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { DisclaimerDialog } from '../../src/components/DisclaimerDialog'
import { useDisclaimerOnFirstRun } from '../../src/hooks/useDisclaimerOnFirstRun'
import {
  DISCLAIMER_SEEN_KEY,
  disclaimerSections,
  readDisclaimerSeen,
  writeDisclaimerSeen,
} from '../../src/lib/disclaimer'
import { beaconConfigured } from '../../src/services/usage'
import { useUiStore } from '../../src/state/uiStore'

beforeEach(() => {
  localStorage.clear()
  useUiStore.setState({ overlay: null })
})

afterEach(() => {
  vi.unstubAllGlobals()
})

const usageOf = (beacon: boolean) => disclaimerSections(beacon).find((s) => s.id === 'usage')!

describe('disclaimer sections', () => {
  it('has the usage section describe what is sent only when the beacon is configured', () => {
    expect(usageOf(true).term).toContain('anonymous usage information: that the app was opened')
    expect(usageOf(true).term).toContain('Do Not Track')
    expect(usageOf(false).term).toBe('This build sends no usage information.')
    expect(usageOf(false).light).toBeUndefined()
  })

  it('has no hosted-service or sync promises and no nightly backup', () => {
    const all = JSON.stringify(disclaimerSections(true))
    expect(all).not.toMatch(/hosted service|every night|nightly/i)
    expect(all).toContain('no account and no sync')
    expect(disclaimerSections(true).map((s) => s.id)).toEqual([
      'warranty',
      'support',
      'data',
      'privacy',
      'usage',
      'liability',
    ])
  })

  it('points to the in-app reporter, not GitHub', () => {
    expect(disclaimerSections(false).find((s) => s.id === 'support')!.term).toContain('"Report a Problem or Idea"')
    expect(JSON.stringify(disclaimerSections(false))).not.toMatch(/github/i)
  })

  it("DISCLAIMER.md carries the same wording as the app's notice", () => {
    const md = readFileSync(resolve(__dirname, '../../DISCLAIMER.md'), 'utf8')
    for (const section of disclaimerSections(true)) {
      if (section.id === 'usage') continue
      expect(md, section.id).toContain(`**${section.heading}** ${section.term}`)
      if (section.light) expect(md, section.id).toContain(`*${section.light}*`)
    }
    expect(md).toContain('**Basic usage information.**')
  })
})

describe('seen flag', () => {
  it('is false until written, then true, under the jotcalc storage name', () => {
    expect(DISCLAIMER_SEEN_KEY).toBe('jotcalc-disclaimer-v1')
    expect(readDisclaimerSeen()).toBe(false)
    writeDisclaimerSeen()
    expect(readDisclaimerSeen()).toBe(true)
    expect(localStorage.getItem('jotcalc-disclaimer-v1')).toBe('1')
  })

  it('treats blocked storage as not seen and does not throw', () => {
    const blocked = vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new Error('blocked')
    })
    expect(readDisclaimerSeen()).toBe(false)
    blocked.mockRestore()
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('blocked')
    })
    expect(() => writeDisclaimerSeen()).not.toThrow()
  })
})

describe('DisclaimerDialog', () => {
  it('renders nothing while closed', () => {
    render(<DisclaimerDialog open={false} onClose={() => {}} />)
    expect(screen.queryByRole('dialog')).toBeNull()
  })

  it('in a build without a beacon says no usage information is sent', () => {
    expect(beaconConfigured()).toBe(false)
    render(<DisclaimerDialog open onClose={() => {}} />)
    expect(screen.getByText('This build sends no usage information.')).toBeInTheDocument()
    expect(screen.queryByText(/that the app was opened/)).toBeNull()
  })

  it('in a build with a beacon discloses the usage counts', () => {
    vi.stubGlobal('__BEACON_URL__', 'https://beacon.example.test/e')
    expect(beaconConfigured()).toBe(true)
    render(<DisclaimerDialog open onClose={() => {}} />)
    expect(screen.getByText(/that the app was opened, and that a sheet showed a calculated value/)).toBeInTheDocument()
    expect(screen.queryByText('This build sends no usage information.')).toBeNull()
  })

  it('closes from Got it and from the close button', () => {
    const onClose = vi.fn()
    render(<DisclaimerDialog open onClose={onClose} />)
    fireEvent.click(screen.getByRole('button', { name: 'Got it' }))
    fireEvent.click(screen.getByRole('button', { name: 'Close about using JotCalc' }))
    expect(onClose).toHaveBeenCalledTimes(2)
  })
})

describe('useDisclaimerOnFirstRun', () => {
  it('opens on a first run, records the dismissal, and then stays closed', () => {
    const first = renderHook(() => useDisclaimerOnFirstRun(false))
    expect(useUiStore.getState().overlay).toBe('disclaimer')
    expect(readDisclaimerSeen()).toBe(false)
    first.result.current()
    expect(useUiStore.getState().overlay).toBeNull()
    expect(readDisclaimerSeen()).toBe(true)
    first.unmount()

    renderHook(() => useDisclaimerOnFirstRun(false))
    expect(useUiStore.getState().overlay).toBeNull()
  })

  it('hands over to the release notes when the launch has some', () => {
    const { result } = renderHook(() => useDisclaimerOnFirstRun(true))
    expect(useUiStore.getState().overlay).toBe('disclaimer')
    result.current()
    expect(useUiStore.getState().overlay).toBe('whats-new')
  })
})
