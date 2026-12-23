/**
 * Status-bar save state (B4). Sheets are stored on this device, so being
 * offline never blocks a save; it is reported alongside, not instead.
 */

export type SaveState = 'saved' | 'saving' | 'error'
export type SaveDot = 'ok' | 'pending' | 'offline' | 'error'
export type SaveStatus = { label: string; dot: SaveDot }

export function saveStatus(state: SaveState, online: boolean): SaveStatus {
  if (state === 'error') return { label: "Couldn't save on this device", dot: 'error' }
  if (state === 'saving') return { label: 'Saving…', dot: 'pending' }
  return online
    ? { label: 'Saved on this device', dot: 'ok' }
    : { label: 'Saved on this device. Offline.', dot: 'offline' }
}
