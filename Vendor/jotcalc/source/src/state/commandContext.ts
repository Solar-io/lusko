import { COMMANDS } from '../lib/commands'
import type { Command, CommandActions, CommandContext, Shortcut } from '../lib/commands'
import { formatShortcut } from '../lib/commands'
import { reportAvailable } from '../report/settings'
import { deriveSheetTitle, UNTITLED } from '../lib/sheetText'
import { useDocumentStore } from './documentStore'
import { useSheetsStore } from './sheetsStore'
import { useThemeStore } from './themeStore'
import { useUiStore } from './uiStore'

/**
 * Glue between the command registry (lib/commands.ts, pure) and the running
 * app: the context a command runs in, read from the stores at the moment it
 * runs, and which commands the keyboard layer answers to.
 */

export function buildCommandContext(actions: CommandActions): CommandContext {
  const { sheetId, content } = useDocumentStore.getState()
  const { sheets } = useSheetsStore.getState()
  const open = sheets.find((sheet) => sheet.id === sheetId)
  return {
    sheetName: deriveSheetTitle(content) ?? UNTITLED,
    sheetCount: sheets.length,
    sheetHasContent: content.trim() !== '',
    sheetPinned: open?.favorite === true,
    overlay: useUiStore.getState().overlay,
    themeMode: useThemeStore.getState().mode,
    apple: isApplePlatform(),
    reportAvailable: reportAvailable(),
    actions,
  }
}

/**
 * Commands whose screen does not exist yet. Their shortcuts are left to the
 * browser until it does, so no key is ever bound to nothing: the summary
 * panel (⌘.) arrived in phase 5 and the command palette (⌘K) in phase 6, so
 * the set is empty now; it stays as the place to park a future command.
 */
const NOT_YET_BUILT: ReadonlySet<string> = new Set<string>()

/** The registry commands the keyboard layer (and the shortcut list) use today. */
export const LIVE_COMMANDS: readonly Command[] = COMMANDS.filter((command) => !NOT_YET_BUILT.has(command.id))

export function isApplePlatform(): boolean {
  if (typeof navigator === 'undefined') return true
  return /Mac|iPhone|iPad|iPod/i.test(navigator.platform || navigator.userAgent)
}

/** The shortcut of a registry command, formatted for this platform (`⌘N` / `Ctrl+N`). */
export function shortcutLabel(id: string): string | undefined {
  const shortcut: Shortcut | undefined = COMMANDS.find((command) => command.id === id)?.shortcut
  return shortcut ? formatShortcut(shortcut, isApplePlatform()) : undefined
}
