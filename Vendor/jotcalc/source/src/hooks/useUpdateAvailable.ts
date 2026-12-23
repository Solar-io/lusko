import { useEffect, useRef, useState } from 'react'
import { APP_VERSION } from '../lib/appRelease'
import { fetchLatestVersion, isNewerVersion, UPDATE_CHECK_INTERVAL_MS, UPDATE_CHECK_RETURN_MIN_GAP_MS } from '../lib/updateCheck'

/**
 * Whether a newer build of the app has been published. Checks every four
 * hours while the app is open, and when the person comes back to it after at
 * least half an hour since the last check. Once one is found it stays found.
 * A failed check says nothing and the next one tries again.
 */
export function useUpdateAvailable(): boolean {
  const [available, setAvailable] = useState(false)
  const lastCheck = useRef(0)

  useEffect(() => {
    let cancelled = false
    const check = async () => {
      lastCheck.current = Date.now()
      const latest = await fetchLatestVersion(import.meta.env.BASE_URL)
      if (!cancelled && isNewerVersion(latest, APP_VERSION)) setAvailable(true)
    }
    const timer = window.setInterval(() => void check(), UPDATE_CHECK_INTERVAL_MS)
    const onVisible = () => {
      if (document.visibilityState === 'visible' && Date.now() - lastCheck.current >= UPDATE_CHECK_RETURN_MIN_GAP_MS) {
        void check()
      }
    }
    lastCheck.current = Date.now()
    document.addEventListener('visibilitychange', onVisible)
    return () => {
      cancelled = true
      window.clearInterval(timer)
      document.removeEventListener('visibilitychange', onVisible)
    }
  }, [])

  return available
}
