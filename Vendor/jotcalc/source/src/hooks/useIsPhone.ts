import { useSyncExternalStore } from 'react'

/**
 * The phone breakpoint (build plan 1.6): phone below 768px. The number lives
 * here, for what mounts (the app bar, total bar, token strip, keypad and the
 * full-screen sheet list), and in the `@media (max-width: 767px)` blocks of
 * index.css, for the layout. The e2e case at 767 and 768 keeps the two honest.
 */
export const PHONE_QUERY = '(max-width: 767px)'

function phoneQuery(): MediaQueryList | null {
  if (typeof window === 'undefined' || typeof window.matchMedia !== 'function') return null
  return window.matchMedia(PHONE_QUERY)
}

/** True when the viewport is phone-sized right now (for code outside React). */
export function isPhoneViewport(): boolean {
  return phoneQuery()?.matches ?? false
}

function subscribe(onChange: () => void): () => void {
  const query = phoneQuery()
  if (!query) return () => {}
  query.addEventListener('change', onChange)
  return () => query.removeEventListener('change', onChange)
}

/** Whether the viewport is phone-sized, re-rendering when it crosses 768px. */
export function useIsPhone(): boolean {
  return useSyncExternalStore(subscribe, isPhoneViewport, () => false)
}
