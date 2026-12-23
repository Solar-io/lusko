import { useEffect, useState } from 'react'

/**
 * The current time, refreshed every `intervalMs` (a minute by default), so
 * relative labels ("Just now", "Today", "14 min ago") move on while nothing
 * else on the screen changes.
 */
export function useNow(intervalMs = 60_000): number {
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), intervalMs)
    return () => window.clearInterval(timer)
  }, [intervalMs])
  return now
}
