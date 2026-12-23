/**
 * Time labels.
 *
 * `formatRelativeTime` is the sheet-list label. Buckets, first match wins:
 *   < 60s                 -> "Just now"
 *   same calendar day     -> "Today"
 *   previous calendar day -> "Yesterday"
 *   older                 -> "MMM d" short date (e.g. "Sep 24")
 *
 * `formatAgo` is the running-age label used for the exchange rates
 * ("Rates updated 14 min ago").
 */

const MONTHS = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
] as const

const MINUTE = 60_000
const HOUR = 60 * MINUTE
const DAY = 24 * HOUR

function startOfDay(date: Date): number {
  return new Date(date.getFullYear(), date.getMonth(), date.getDate()).getTime()
}

export function formatRelativeTime(updatedAt: number, now: number = Date.now()): string {
  const age = now - updatedAt
  if (age < MINUTE) return 'Just now'

  const today = startOfDay(new Date(now))
  if (updatedAt >= today) return 'Today'
  if (updatedAt >= today - DAY) return 'Yesterday'

  const d = new Date(updatedAt)
  return `${MONTHS[d.getMonth()]} ${d.getDate()}`
}

/** "just now" under a minute, then whole minutes, hours, days: "14 min ago", "2 h ago", "3 d ago". */
export function formatAgo(timestamp: number, now: number = Date.now()): string {
  const age = now - timestamp
  if (age < MINUTE) return 'just now'
  if (age < HOUR) return `${Math.floor(age / MINUTE)} min ago`
  if (age < DAY) return `${Math.floor(age / HOUR)} h ago`
  return `${Math.floor(age / DAY)} d ago`
}
