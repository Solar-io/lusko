import { useEffect, useState } from 'react'
import { APP_VERSION, RELEASES } from '../lib/appRelease'
import { readLastSeenVersion, releasesSinceLastSeen, writeLastSeenVersion } from '../lib/whatsNew'
import type { Release } from '../lib/whatsNew'
import { useUiStore } from '../state/uiStore'

/**
 * The launch half of What's new: once per app start, work out which releases
 * this browser has not seen, record the running version, and open the popup
 * if there is anything to show. Returns the releases for the popup.
 *
 * The read happens in the state initializer, before the effect records the
 * version, and is pure, so StrictMode's double call reads the same thing
 * twice. The effect only writes the same version and opens the same overlay,
 * so running it twice changes nothing.
 */
export function useWhatsNewOnLaunch(): readonly Release[] {
  const [releases] = useState(() => releasesSinceLastSeen(readLastSeenVersion(), APP_VERSION, RELEASES))

  useEffect(() => {
    writeLastSeenVersion(APP_VERSION)
    const ui = useUiStore.getState()
    if (releases.length > 0 && ui.overlay === null) ui.openOverlay('whats-new')
  }, [releases])

  return releases
}
