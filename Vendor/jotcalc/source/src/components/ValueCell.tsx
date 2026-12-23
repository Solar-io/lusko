import { useEffect, useLayoutEffect, useRef, useState } from 'react'
import type { ReactNode } from 'react'
import clsx from 'clsx'
import { copyTextForRow } from '../lib/rowValue'
import type { RowValue } from '../lib/rowValue'
import { WarningIcon } from './icons'

/**
 * The value column of a ledger row: one sticky cell spanning the number track
 * and the unit track (widths from --lg-num / --lg-unit in index.css).
 *
 * Numbers are right-aligned on the track boundary and units start just after
 * it, so every value in a sheet lines up on one edge. An error takes the whole
 * width for its plain-language reason. Clicking a cell copies what it shows;
 * the cell flashes and the unit track reads `Copied` for a second.
 */

const COPIED_FLASH_MS = 1000

type ValueCellProps = {
  value: RowValue
  /**
   * Copy as if clicked whenever this changes (the "Copy this line's value"
   * command, ⌘⇧C). The value it mounts with does nothing.
   */
  copySignal?: number
}

export function ValueCell({ value, copySignal = 0 }: ValueCellProps) {
  const [copied, setCopied] = useState(false)
  // Wrapped in an object: React 19's useRef typing makes `.current` itself
  // readonly, but the object's properties stay assignable.
  const timerRef = useRef<{ id?: number }>({})

  useEffect(() => {
    const timer = timerRef.current
    return () => window.clearTimeout(timer.id)
  }, [])

  const copyText = copyTextForRow(value)
  const copyable = copyText !== ''

  const handleCopy = () => {
    if (!copyable) return
    void navigator.clipboard?.writeText(copyText).catch(() => {
      // Clipboard can be unavailable (permissions, non-focused document).
      // The flash still fires so the interaction stays discoverable; the
      // copy itself is best-effort by design (local-first notepad).
    })
    setCopied(true)
    window.clearTimeout(timerRef.current.id)
    timerRef.current.id = window.setTimeout(() => setCopied(false), COPIED_FLASH_MS)
  }

  const handleCopyRef = useRef(handleCopy)
  useLayoutEffect(() => {
    handleCopyRef.current = handleCopy
  })
  // Only a CHANGE of the signal copies: a row that mounts with one (lines
  // shifting under an old request) stays quiet.
  const seenSignalRef = useRef({ value: copySignal })
  useEffect(() => {
    const changed = seenSignalRef.current.value !== copySignal
    seenSignalRef.current.value = copySignal
    // 0 is "no request for this row" (the request moved to another line).
    if (changed && copySignal !== 0) handleCopyRef.current()
  }, [copySignal])

  // `role="status"` so the confirmation is announced, not only painted.
  const unitTrack = (unit: string | null): ReactNode =>
    copied ? (
      <span className="value-unit value-copied" role="status">
        Copied
      </span>
    ) : (
      unit !== null && <span className="value-unit unit">{unit}</span>
    )

  let body: ReactNode = null
  let title: string | undefined
  switch (value.kind) {
    case 'value':
      title = copyText
      body = (
        <>
          <span className="value-number ink">{value.number}</span>
          {unitTrack(value.unit)}
        </>
      )
      break
    case 'section':
      title = copyText
      body = (
        <>
          <span className="value-number value-section">{value.number}</span>
          {unitTrack(value.unit)}
        </>
      )
      break
    case 'section-mixed':
      title = 'This section mixes units, so it has no single total.'
      body = <span className="value-number value-muted">mixed</span>
      break
    case 'pending':
      body = <span className="value-number value-muted value-pending">…</span>
      break
    case 'error':
      title = `${value.reason}. ${value.nextStep}`
      body = (
        <span className="value-error">
          <WarningIcon size={13} strokeWidth={2} className="value-error-icon" />
          <span className="value-error-text">{value.reason}</span>
        </span>
      )
      break
    case 'none':
      break
  }

  return (
    <div
      className={clsx('value-cell', copyable && 'copyable', copied && 'copied')}
      title={title}
      // Keep the editor focused: a value-cell click must not blur the
      // textarea (the caret would vanish mid-session).
      onMouseDown={(event) => event.preventDefault()}
      onClick={handleCopy}
    >
      {body}
    </div>
  )
}
