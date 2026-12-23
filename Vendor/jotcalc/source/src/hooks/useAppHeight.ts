import { useEffect } from 'react'
import { keyboardAppHeight } from '../lib/viewport'

/**
 * While `active` (a phone), follows the visual viewport: when the system
 * keyboard is up, `--app-height` on <html> is the height left above it and
 * `data-keyboard="up"` drops the bottom safe-area padding the keyboard now
 * covers; when it goes down both are removed and the app is `100dvh` again.
 *
 * A browser that scrolled the page to reveal the focused field is scrolled
 * back: the app has just shrunk to fit above the keyboard, and the ledger's
 * own scroller keeps the caret in view.
 */
export function useAppHeight(active: boolean): void {
  useEffect(() => {
    const viewport = typeof window === 'undefined' ? undefined : window.visualViewport
    if (!active || !viewport) return
    const root = document.documentElement

    const update = () => {
      const height = keyboardAppHeight(window.innerHeight, viewport.height)
      if (height === null) {
        root.style.removeProperty('--app-height')
        root.style.removeProperty('--app-top')
        root.removeAttribute('data-keyboard')
        return
      }
      root.style.setProperty('--app-height', height)
      // iOS pans the visual viewport down the page to show the caret: the
      // app must sit where the visible area is, or its bottom edge (the token
      // strip) is left floating above or behind the keyboard.
      root.style.setProperty('--app-top', `${Math.max(0, Math.round(viewport.offsetTop))}px`)
      root.setAttribute('data-keyboard', 'up')
      if (window.scrollY !== 0) window.scrollTo(0, 0)
    }

    update()
    viewport.addEventListener('resize', update)
    viewport.addEventListener('scroll', update)
    return () => {
      viewport.removeEventListener('resize', update)
      viewport.removeEventListener('scroll', update)
      root.style.removeProperty('--app-height')
      root.style.removeProperty('--app-top')
      root.removeAttribute('data-keyboard')
    }
  }, [active])
}
