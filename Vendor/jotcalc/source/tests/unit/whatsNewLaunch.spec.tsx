import { fireEvent, render, renderHook, screen, within } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { WhatsNewDialog } from '../../src/components/WhatsNewDialog'
import { useWhatsNewOnLaunch } from '../../src/hooks/useWhatsNewOnLaunch'
import { useUiStore } from '../../src/state/uiStore'

/**
 * The launch half of What's new against a fixed build: version 2.1.0 with
 * three releases in its changelog. The hook is what App runs once per start.
 */
vi.mock('../../src/lib/appRelease', () => {
  const releases = [
    {
      version: '2.1.0',
      date: '2026-11-20',
      features: ['You can now pin a sheet from the palette.'],
      fixes: ['Totals no longer skip the last line.'],
    },
    { version: '2.0.0', date: '2026-11-10', features: ['Sheets can be exported as HTML.'], fixes: [] },
    { version: '1.0.0', date: '2026-11-02', features: ['First release.'], fixes: [] },
  ]
  return { APP_VERSION: '2.1.0', RELEASES: releases, CURRENT_RELEASE: releases[0] }
})

const KEY = 'jotcalc-last-seen-version'

beforeEach(() => {
  localStorage.clear()
  useUiStore.setState({ overlay: null, settingsSection: null })
})

afterEach(() => {
  localStorage.clear()
})

describe('useWhatsNewOnLaunch', () => {
  it('first visit: no popup, and the version is recorded', () => {
    const { result } = renderHook(() => useWhatsNewOnLaunch())
    expect(result.current).toEqual([])
    expect(useUiStore.getState().overlay).toBeNull()
    expect(localStorage.getItem(KEY)).toBe('2.1.0')
  })

  it('same version as last time: no popup', () => {
    localStorage.setItem(KEY, '2.1.0')
    const { result } = renderHook(() => useWhatsNewOnLaunch())
    expect(result.current).toEqual([])
    expect(useUiStore.getState().overlay).toBeNull()
  })

  it('an older last-seen version opens the popup with every release since, once', () => {
    localStorage.setItem(KEY, '1.0.0')
    const first = renderHook(() => useWhatsNewOnLaunch())
    expect(first.result.current.map((release) => release.version)).toEqual(['2.1.0', '2.0.0'])
    expect(useUiStore.getState().overlay).toBe('whats-new')
    expect(localStorage.getItem(KEY)).toBe('2.1.0')
    first.unmount()

    // Dismissed, then the next start of the same build: nothing.
    useUiStore.getState().closeOverlay()
    const second = renderHook(() => useWhatsNewOnLaunch())
    expect(second.result.current).toEqual([])
    expect(useUiStore.getState().overlay).toBeNull()
  })

  it('blocked storage: no popup and no error', () => {
    const getItem = vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError')
    })
    const setItem = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new DOMException('blocked', 'SecurityError')
    })
    const { result } = renderHook(() => useWhatsNewOnLaunch())
    expect(result.current).toEqual([])
    expect(useUiStore.getState().overlay).toBeNull()
    getItem.mockRestore()
    setItem.mockRestore()
  })
})

describe('WhatsNewDialog', () => {
  const shown = [
    {
      version: '2.1.0',
      date: '2026-11-20',
      features: ['You can now pin a sheet from the palette.'],
      fixes: ['Totals no longer skip the last line.'],
    },
    { version: '2.0.0', date: '2026-11-10', features: ['Sheets can be exported as HTML.'], fixes: [] },
  ]

  it('lists each release with features and fixes apart, and leaves out an empty section', () => {
    render(<WhatsNewDialog open releases={shown} onClose={() => {}} onShowAll={() => {}} />)
    const dialog = screen.getByRole('dialog', { name: "What's new" })
    expect(within(dialog).getByText("You're now on version 2.1.0. Here are the 2 updates since you last opened JotCalc.")).toBeTruthy()

    const latest = within(dialog).getByRole('region', { name: 'Version 2.1.0' })
    expect(within(latest).getByText('This version')).toBeTruthy()
    expect(within(within(latest).getByRole('list', { name: 'New features' })).getAllByRole('listitem').map((item) => item.textContent)).toEqual([
      'You can now pin a sheet from the palette.',
    ])
    expect(within(within(latest).getByRole('list', { name: 'Bug fixes' })).getAllByRole('listitem').map((item) => item.textContent)).toEqual([
      'Totals no longer skip the last line.',
    ])

    const earlier = within(dialog).getByRole('region', { name: 'Version 2.0.0' })
    expect(within(earlier).queryByText('This version')).toBeNull()
    expect(within(earlier).getByRole('list', { name: 'New features' })).toBeTruthy()
    expect(within(earlier).queryByRole('list', { name: 'Bug fixes' })).toBeNull()
    expect(within(earlier).queryByText('Bug fixes')).toBeNull()
  })

  it('Got it closes; Earlier releases opens the full list (1.0.0 is not in the popup)', () => {
    const onClose = vi.fn()
    const onShowAll = vi.fn()
    render(<WhatsNewDialog open releases={shown} onClose={onClose} onShowAll={onShowAll} />)
    fireEvent.click(screen.getByRole('button', { name: 'Earlier releases' }))
    expect(onShowAll).toHaveBeenCalledTimes(1)
    fireEvent.click(screen.getByRole('button', { name: 'Got it' }))
    expect(onClose).toHaveBeenCalledTimes(1)
  })

  it('renders nothing when closed or when there is nothing to show', () => {
    const { container, rerender } = render(
      <WhatsNewDialog open={false} releases={shown} onClose={() => {}} onShowAll={() => {}} />,
    )
    expect(container.innerHTML).toBe('')
    rerender(<WhatsNewDialog open releases={[]} onClose={() => {}} onShowAll={() => {}} />)
    expect(container.innerHTML).toBe('')
  })
})
