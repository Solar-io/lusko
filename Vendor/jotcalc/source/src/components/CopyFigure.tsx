import { useEffect, useRef, useState } from 'react'
import type { ReactNode } from 'react'
import clsx from 'clsx'

/** How long "Copied" shows, as on a ledger row (ValueCell) */
const COPIED_FLASH_MS = 1000

type CopyFigureProps = {
  /** The exact text a click copies, in the ledger rows' format (`2,100.00 USD`) */
  text: string
  className?: string
  children: ReactNode
}

/**
 * A figure in the summary (the TOTAL, a section's subtotal) that copies
 * itself when clicked or tapped, like a ledger row's value cell, and says
 * "Copied" for a moment.
 */
export function CopyFigure({ text, className, children }: CopyFigureProps) {
  const [copied, setCopied] = useState(false)
  const timerRef = useRef<{ id?: number }>({})

  useEffect(() => {
    const timer = timerRef.current
    return () => window.clearTimeout(timer.id)
  }, [])

  const copy = () => {
    void navigator.clipboard?.writeText(text).catch(() => {
      // Best-effort, as on the rows: the flash still confirms the click.
    })
    setCopied(true)
    window.clearTimeout(timerRef.current.id)
    timerRef.current.id = window.setTimeout(() => setCopied(false), COPIED_FLASH_MS)
  }

  return (
    <button
      type="button"
      className={clsx('copy-figure', className, copied && 'copied')}
      title={`Copy ${text}`}
      aria-label={`Copy ${text}`}
      onClick={copy}
    >
      {children}
      {copied && (
        <span className="copy-figure-done" role="status">
          Copied
        </span>
      )}
    </button>
  )
}
