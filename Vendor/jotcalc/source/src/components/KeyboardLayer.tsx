import { useEffect } from 'react'
import { matchShortcut } from '../lib/commands'
import type { CommandActions } from '../lib/commands'
import { buildCommandContext, LIVE_COMMANDS } from '../state/commandContext'
import { useUiStore } from '../state/uiStore'

/**
 * The app's one global `keydown` listener (build plan 1.5). Every binding
 * comes from the command registry, so the keys here, the shortcut list and
 * (from phase 6) the palette can never disagree.
 *
 * While an overlay is open it answers to nothing except mod+K, which closes
 * the palette. Keys the editor, the sidebar filter and the menus handle
 * themselves (Esc, ↑↓, Enter) are not global and never reach this layer's
 * table: every registry shortcut needs ⌘ or Ctrl.
 */
export function KeyboardLayer({ actions }: { actions: CommandActions }) {
  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (event.defaultPrevented || event.isComposing) return
      const context = buildCommandContext(actions)

      if (context.overlay !== null) {
        const modK = (event.metaKey || event.ctrlKey) && event.key.toLowerCase() === 'k'
        if (context.overlay === 'palette' && modK) {
          event.preventDefault()
          useUiStore.getState().closeOverlay()
        }
        return
      }

      const command = matchShortcut(event, LIVE_COMMANDS, context)
      if (!command) return
      event.preventDefault()
      void command.run(context)
    }
    document.addEventListener('keydown', onKeyDown)
    return () => document.removeEventListener('keydown', onKeyDown)
  }, [actions])

  return null
}
