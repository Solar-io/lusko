import type { MatchRange } from '../lib/commands'
import { matchRanges } from '../lib/commands'

/**
 * `text` with the first match of `query` wrapped in a `<mark>` (one
 * contiguous, case-insensitive run: the same rule the palette uses).
 */
export function Highlight({ text, query }: { text: string; query: string }) {
  return <HighlightRanges text={text} ranges={matchRanges(text, query)} />
}

/** `text` with each `[start, end)` run wrapped in a `<mark>`; ranges are in order and do not overlap. */
export function HighlightRanges({ text, ranges }: { text: string; ranges: readonly MatchRange[] }) {
  if (ranges.length === 0) return <>{text}</>
  const parts = []
  let at = 0
  for (const [start, end] of ranges) {
    if (start > at) parts.push(text.slice(at, start))
    parts.push(
      <mark key={start} className="match">
        {text.slice(start, end)}
      </mark>,
    )
    at = end
  }
  if (at < text.length) parts.push(text.slice(at))
  return <>{parts}</>
}
