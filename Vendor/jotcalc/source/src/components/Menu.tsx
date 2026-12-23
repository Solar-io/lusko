import { useEffect, useId, useRef, useState } from 'react'
import type { KeyboardEvent, ReactNode } from 'react'
import clsx from 'clsx'

/**
 * Menu button (build plan 1.9): a button that opens a `role="menu"` list.
 *
 * Keyboard, following the WAI-ARIA menu button pattern:
 * - on the button: Enter, Space and ↓ open the menu on the first item, ↑ on the last;
 * - in the menu: ↑↓ move (wrapping), Home / End jump, Enter or Space runs the item,
 *   Esc closes and puts focus back on the button, Tab closes and moves on.
 * A press outside closes it without moving focus. Running an item closes the
 * menu and returns focus to the button before the item's action runs, so an
 * action that moves focus elsewhere (the editor, a file picker) wins.
 */

export type MenuItem = {
  id: string
  label: string
  /** Muted text at the right edge */
  hint?: string
  icon?: ReactNode
  /** Destructive action: drawn in the error colour */
  danger?: boolean
  /** Draw a divider above this item */
  separated?: boolean
  onSelect: () => void
}

type MenuProps = {
  /** Accessible name of the menu, e.g. "Export this sheet" */
  label: string
  items: MenuItem[]
  /** What the button shows */
  button: ReactNode
  buttonClassName: string
  /** The button's accessible name, when its content is only an icon */
  buttonLabel?: string
  /** Extra hook for tests and styling on the wrapper */
  className?: string
}

export function Menu({ label, items, button, buttonClassName, buttonLabel, className }: MenuProps) {
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState(0)
  const wrapperRef = useRef<HTMLDivElement>(null)
  const buttonRef = useRef<HTMLButtonElement>(null)
  const itemRefs = useRef<Array<HTMLButtonElement | null>>([])
  const menuId = useId()

  const openAt = (index: number) => {
    setActive(index)
    setOpen(true)
  }

  const close = (returnFocus: boolean) => {
    setOpen(false)
    if (returnFocus) buttonRef.current?.focus()
  }

  // Focus follows the active item while the menu is open.
  useEffect(() => {
    if (open) itemRefs.current[active]?.focus()
  }, [open, active])

  // A press anywhere else closes the menu.
  useEffect(() => {
    if (!open) return
    const onPointerDown = (event: PointerEvent) => {
      if (!wrapperRef.current?.contains(event.target as Node)) setOpen(false)
    }
    document.addEventListener('pointerdown', onPointerDown)
    return () => document.removeEventListener('pointerdown', onPointerDown)
  }, [open])

  const last = items.length - 1

  const onButtonKeyDown = (event: KeyboardEvent<HTMLButtonElement>) => {
    if (event.key === 'ArrowDown') {
      event.preventDefault()
      openAt(0)
    } else if (event.key === 'ArrowUp') {
      event.preventDefault()
      openAt(last)
    }
  }

  const onMenuKeyDown = (event: KeyboardEvent<HTMLDivElement>) => {
    switch (event.key) {
      case 'ArrowDown':
        event.preventDefault()
        setActive((index) => (index >= last ? 0 : index + 1))
        break
      case 'ArrowUp':
        event.preventDefault()
        setActive((index) => (index <= 0 ? last : index - 1))
        break
      case 'Home':
        event.preventDefault()
        setActive(0)
        break
      case 'End':
        event.preventDefault()
        setActive(last)
        break
      case 'Escape':
        event.preventDefault()
        // Keep Escape from reaching the global keyboard layer.
        event.stopPropagation()
        close(true)
        break
      case 'Tab':
        // Hand focus to the button first, so the browser's Tab moves on from
        // there instead of from an item that is about to be removed.
        buttonRef.current?.focus()
        setOpen(false)
        break
      default:
        break
    }
  }

  const run = (item: MenuItem) => {
    close(true)
    item.onSelect()
  }

  return (
    <div className={clsx('menu', className)} ref={wrapperRef}>
      <button
        ref={buttonRef}
        type="button"
        className={buttonClassName}
        aria-label={buttonLabel}
        aria-haspopup="menu"
        aria-expanded={open}
        aria-controls={open ? menuId : undefined}
        onClick={() => (open ? close(false) : openAt(0))}
        onKeyDown={onButtonKeyDown}
      >
        {button}
      </button>
      {open && (
        <div id={menuId} role="menu" aria-label={label} className="menu-list" onKeyDown={onMenuKeyDown}>
          {items.map((item, index) => (
            <div key={item.id} role="none" className={clsx(item.separated && 'menu-separated')}>
              <button
                ref={(element) => {
                  itemRefs.current[index] = element
                }}
                type="button"
                role="menuitem"
                tabIndex={index === active ? 0 : -1}
                className={clsx('menu-option', item.danger && 'danger')}
                onClick={() => run(item)}
                onPointerEnter={() => setActive(index)}
              >
                {item.icon && <span className="menu-option-icon">{item.icon}</span>}
                <span className="menu-option-label">{item.label}</span>
                {item.hint && <span className="menu-option-hint">{item.hint}</span>}
              </button>
            </div>
          ))}
        </div>
      )}
    </div>
  )
}
