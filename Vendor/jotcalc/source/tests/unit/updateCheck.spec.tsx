import { act, fireEvent, render, renderHook, screen } from '@testing-library/react'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { UpdateNotice } from '../../src/components/UpdateNotice'
import { useUpdateAvailable } from '../../src/hooks/useUpdateAvailable'
import { fetchLatestVersion, isNewerVersion } from '../../src/lib/updateCheck'

/** A fixed running build: version 2.1.0. */
vi.mock('../../src/lib/appRelease', () => ({ APP_VERSION: '2.1.0', RELEASES: [], CURRENT_RELEASE: undefined }))

const HOUR = 60 * 60 * 1000
const fetchMock = vi.fn()

function answerWith(version: string) {
  fetchMock.mockResolvedValue({ ok: true, json: async () => ({ version }) })
}

/** Let the pending fetch promise chain settle. */
async function settle() {
  await act(async () => {
    await Promise.resolve()
    await Promise.resolve()
    await Promise.resolve()
  })
}

function setVisibility(state: 'visible' | 'hidden') {
  Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => state })
  document.dispatchEvent(new Event('visibilitychange'))
}

beforeEach(() => {
  vi.useFakeTimers()
  vi.setSystemTime(new Date('2026-11-20T09:00:00Z'))
  fetchMock.mockReset()
  vi.stubGlobal('fetch', fetchMock)
})

afterEach(() => {
  vi.useRealTimers()
  vi.unstubAllGlobals()
})

describe('isNewerVersion', () => {
  it('is true only for a readable, newer version', () => {
    expect(isNewerVersion('2.2.0', '2.1.0')).toBe(true)
    expect(isNewerVersion('2.1.0', '2.1.0')).toBe(false)
    expect(isNewerVersion('2.0.9', '2.1.0')).toBe(false)
    expect(isNewerVersion(null, '2.1.0')).toBe(false)
  })
})

describe('fetchLatestVersion', () => {
  it('asks for version.json under the base, uncached', async () => {
    answerWith('2.2.0')
    expect(await fetchLatestVersion('/jotcalc/', 1234)).toBe('2.2.0')
    expect(fetchMock).toHaveBeenCalledWith('/jotcalc/version.json?t=1234', { cache: 'no-store' })
  })

  it('gives null for a failed request, an error status, or something that is not the file', async () => {
    fetchMock.mockRejectedValueOnce(new TypeError('offline'))
    expect(await fetchLatestVersion('/')).toBeNull()
    fetchMock.mockResolvedValueOnce({ ok: false, json: async () => ({ version: '9.0.0' }) })
    expect(await fetchLatestVersion('/')).toBeNull()
    fetchMock.mockResolvedValueOnce({ ok: true, json: async () => { throw new SyntaxError('html') } })
    expect(await fetchLatestVersion('/')).toBeNull()
    fetchMock.mockResolvedValueOnce({ ok: true, json: async () => ({ version: 'soon' }) })
    expect(await fetchLatestVersion('/')).toBeNull()
  })
})

describe('useUpdateAvailable', () => {
  it('does not check at launch', () => {
    answerWith('2.2.0')
    renderHook(() => useUpdateAvailable())
    expect(fetchMock).not.toHaveBeenCalled()
  })

  it('shows an update after the four-hour check finds a newer version', async () => {
    answerWith('2.2.0')
    const { result } = renderHook(() => useUpdateAvailable())
    await act(async () => {
      vi.advanceTimersByTime(4 * HOUR - 1000)
    })
    expect(fetchMock).not.toHaveBeenCalled()
    await act(async () => {
      vi.advanceTimersByTime(1000)
    })
    await settle()
    expect(fetchMock).toHaveBeenCalledTimes(1)
    expect(result.current).toBe(true)
  })

  it('says nothing when the published version is the same', async () => {
    answerWith('2.1.0')
    const { result } = renderHook(() => useUpdateAvailable())
    await act(async () => {
      vi.advanceTimersByTime(4 * HOUR)
    })
    await settle()
    expect(fetchMock).toHaveBeenCalledTimes(1)
    expect(result.current).toBe(false)
  })

  it('says nothing when the check fails, and tries again at the next one', async () => {
    fetchMock.mockRejectedValue(new TypeError('offline'))
    const { result } = renderHook(() => useUpdateAvailable())
    await act(async () => {
      vi.advanceTimersByTime(4 * HOUR)
    })
    await settle()
    expect(result.current).toBe(false)
    answerWith('2.2.0')
    await act(async () => {
      vi.advanceTimersByTime(4 * HOUR)
    })
    await settle()
    expect(fetchMock).toHaveBeenCalledTimes(2)
    expect(result.current).toBe(true)
  })

  it('checks when the person comes back after a while, but not on every focus', async () => {
    answerWith('2.1.0')
    renderHook(() => useUpdateAvailable())
    // Back after 10 minutes: too soon.
    await act(async () => {
      vi.advanceTimersByTime(10 * 60 * 1000)
    })
    act(() => setVisibility('hidden'))
    act(() => setVisibility('visible'))
    await settle()
    expect(fetchMock).not.toHaveBeenCalled()
    // Back after 40 minutes: checks once.
    await act(async () => {
      vi.advanceTimersByTime(30 * 60 * 1000)
    })
    act(() => setVisibility('visible'))
    await settle()
    expect(fetchMock).toHaveBeenCalledTimes(1)
    // Switching away and straight back again: throttled.
    act(() => setVisibility('hidden'))
    act(() => setVisibility('visible'))
    await settle()
    expect(fetchMock).toHaveBeenCalledTimes(1)
  })

  it('a check on return can find the update', async () => {
    answerWith('3.0.0')
    const { result } = renderHook(() => useUpdateAvailable())
    await act(async () => {
      vi.advanceTimersByTime(HOUR)
    })
    act(() => setVisibility('visible'))
    await settle()
    expect(result.current).toBe(true)
  })

  it('does not check while the tab is hidden', async () => {
    answerWith('3.0.0')
    renderHook(() => useUpdateAvailable())
    await act(async () => {
      vi.advanceTimersByTime(HOUR)
    })
    act(() => setVisibility('hidden'))
    await settle()
    expect(fetchMock).not.toHaveBeenCalled()
  })
})

describe('UpdateNotice', () => {
  it('says a new version is ready, and Update calls back', () => {
    const onUpdate = vi.fn()
    render(<UpdateNotice onUpdate={onUpdate} />)
    expect(screen.getByRole('status').textContent).toBe('A new version is ready.Update')
    fireEvent.click(screen.getByRole('button', { name: 'Update' }))
    expect(onUpdate).toHaveBeenCalledTimes(1)
  })
})
