import { describe, expect, it } from 'vitest'
import { saveStatus } from '../../src/lib/saveStatus'

describe('saveStatus', () => {
  it('label and dot for saved / saving / error, online and offline', () => {
    expect(saveStatus('saved', true)).toEqual({ label: 'Saved on this device', dot: 'ok' })
    expect(saveStatus('saved', false)).toEqual({ label: 'Saved on this device. Offline.', dot: 'offline' })
    expect(saveStatus('saving', true)).toEqual({ label: 'Saving…', dot: 'pending' })
    expect(saveStatus('saving', false)).toEqual({ label: 'Saving…', dot: 'pending' })
    expect(saveStatus('error', true)).toEqual({ label: "Couldn't save on this device", dot: 'error' })
    expect(saveStatus('error', false)).toEqual({ label: "Couldn't save on this device", dot: 'error' })
  })
})
